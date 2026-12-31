#!/usr/bin/env node
/**
 * 展开 .cnb.yml 的 include 与 !reference，输出解析后的完整配置。
 * 逻辑移植自 Web 端配置预览（frontend/apps/web/src/lib/cnb-config），
 * 仅做静态展开，不解析变量、分支/事件命中与插件默认参数，未处理 allow_ 系列属性。
 * 文件按当前登录 cnb 的个人权限加载。结果与预期不符时以 CNB 官方文档为准，
 * 最终以流水线实际配置为准。
 */
import { execFile, execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { pathToFileURL } from 'node:url';
import * as yaml from './vendor-js-yaml.mjs';

const REFERENCE_MAX_DEEP = 10;
export const MAX_INCLUDE_NUM = 64;

const hasOwn = (obj, key) => Object.prototype.hasOwnProperty.call(obj, key);
const isObjectLike = (value) => typeof value === 'object' && value !== null;

export class ReferenceType {
  constructor(paths) {
    this.paths = paths;
    this.hash = JSON.stringify(paths);
    this.isReference = true;
  }
}

const isReference = (value) =>
  isObjectLike(value) && hasOwn(value, 'isReference') && value.isReference === true;

function setOwn(obj, key, value) {
  if (key === '__proto__') {
    Object.defineProperty(obj, key, { value, writable: true, enumerable: true, configurable: true });
    return;
  }
  obj[key] = value;
}

const ReferenceYamlType = new yaml.Type('!reference', {
  kind: 'sequence',
  instanceOf: ReferenceType,
  construct(data) {
    return new ReferenceType(data);
  },
});

const OCI_SCHEMA = yaml.DEFAULT_SCHEMA.extend([ReferenceYamlType]);

function cloneDeep(value) {
  if (value instanceof ReferenceType) return new ReferenceType([...value.paths]);
  if (Array.isArray(value)) return value.map(cloneDeep);
  if (isObjectLike(value)) {
    const out = {};
    for (const key of Object.keys(value)) setOwn(out, key, cloneDeep(value[key]));
    return out;
  }
  return value;
}

function getPath(obj, keys) {
  let cur = obj;
  for (const key of keys) {
    if (!isObjectLike(cur) || !hasOwn(cur, key)) return undefined;
    cur = cur[key];
  }
  return cur;
}

function setPath(obj, keys, value) {
  let cur = obj;
  for (let i = 0; i < keys.length - 1; i += 1) {
    const key = keys[i];
    if (!hasOwn(cur, key) || !isObjectLike(cur[key])) setOwn(cur, key, {});
    cur = cur[key];
  }
  setOwn(cur, keys[keys.length - 1], value);
}

export const mergeCustomizer = (objValue, srcValue) => {
  if (isReference(objValue) || isReference(srcValue)) return srcValue;
  if (Array.isArray(objValue) && Array.isArray(srcValue)) return objValue.concat(srcValue);
  return undefined;
};

function baseMerge(target, source) {
  for (const key of Object.keys(source)) {
    const srcValue = source[key];
    const objValue = hasOwn(target, key) ? target[key] : undefined;
    const customized = mergeCustomizer(objValue, srcValue);
    if (customized !== undefined) {
      setOwn(target, key, customized);
      continue;
    }
    if (srcValue === undefined) continue;
    if (isObjectLike(srcValue) && !(srcValue instanceof ReferenceType)) {
      const srcIsArray = Array.isArray(srcValue);
      const objIsArray = Array.isArray(objValue);
      // 与 lodash.mergeWith 一致：对象合入数组时保留数组
      const compatible = srcIsArray
        ? objIsArray
        : objIsArray || (isObjectLike(objValue) && !(objValue instanceof ReferenceType));
      if (!compatible) setOwn(target, key, srcIsArray ? [] : {});
      baseMerge(target[key], srcValue);
    } else {
      setOwn(target, key, srcValue);
    }
  }
  return target;
}

export function mergeWith(target, source) {
  if (isObjectLike(source)) baseMerge(target, source);
  return target;
}

export function parseYaml(content) {
  if (!content) return {};
  const doc = yaml.load(content, { schema: OCI_SCHEMA });
  if (doc == null) return {};
  return JSON.parse(JSON.stringify(doc));
}

function normalizeTokenHost(raw) {
  return raw.trim().toLowerCase().replace(/^api\./, '');
}

function readTokenAuths() {
  try {
    const data = JSON.parse(readFileSync(join(homedir(), '.cnb', 'token'), 'utf8'));
    if (data?.auths && typeof data.auths === 'object') return data.auths;
    if (data?.access_token) {
      let host = null;
      for (const url of [data.platform_url, data.login_host]) {
        if (!url) continue;
        try {
          host = normalizeTokenHost(new URL(url).host);
          if (host) break;
        } catch {}
      }
      return { [host || 'cnb.cool']: data };
    }
  } catch {}
  return {};
}

function readGitRemoteHosts() {
  try {
    const out = execFileSync('git', ['remote', '-v'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const hosts = new Set();
    for (const line of out.split('\n')) {
      const url = line.split(/\s+/).filter(Boolean)[1];
      if (!url) continue;
      let host = null;
      if (/^[^@/]+@[^:/]+:/.test(url) && !/^[a-z]+:\/\//i.test(url)) {
        host = url.slice(url.indexOf('@') + 1, url.indexOf(':'));
      } else {
        try {
          host = new URL(url).host;
        } catch {}
      }
      if (host) hosts.add(normalizeTokenHost(host));
    }
    return [...hosts];
  } catch {
    return [];
  }
}

function endpointHostFromEnv(env = process.env) {
  const raw = env.CNB_API_ENDPOINT?.trim();
  if (!raw) return null;
  try {
    return normalizeTokenHost(new URL(raw).host);
  } catch {
    return null;
  }
}

/**
 * 与 cli/core/utils/resolve-api-domain.js、load-token.js 同口径，确定本次 cnb 实际访问的站点域名。
 * 只接受该站点的 include URL，避免把其它站点的链接按当前站点的仓库读取。
 */
export function resolveSiteHost({ env = process.env, auths, remoteHosts } = {}) {
  const defaultDomain = env.CNB_API_ENDPOINT || 'https://api.cnb.cool';
  let domain = defaultDomain;
  if (!env.CNB_TOKEN_FOR_CODEBUDDY && !env.CNB_TOKEN) {
    const stores = auths ?? readTokenAuths();
    const candidates = [...(remoteHosts ?? readGitRemoteHosts()), endpointHostFromEnv(env)];
    let store;
    for (const candidate of candidates) {
      if (!candidate) continue;
      const key = normalizeTokenHost(candidate);
      if (hasOwn(stores, key)) {
        store = stores[key];
        break;
      }
    }
    if (!store) {
      const hosts = Object.keys(stores);
      if (hosts.length) store = stores[hosts[hosts.length - 1]];
    }
    if (store?.login_host) domain = store.login_host;
  }
  try {
    return normalizeTokenHost(new URL(domain).host);
  } catch {
    return 'cnb.cool';
  }
}

export function parseGitResource(fileurl, siteHost = resolveSiteHost()) {
  let url;
  try {
    url = new URL(fileurl);
  } catch {
    return undefined;
  }
  if (!/^https?:$/.test(url.protocol)) return undefined;
  if (normalizeTokenHost(url.host) !== normalizeTokenHost(siteHost)) return undefined;
  // 与后端一致：只看 pathname，忽略查询串和 #L 行锚点
  let res;
  try {
    res = /^\/(.+)\/-\/(blob|(git\/raw))\/(.+)$/.exec(decodeURIComponent(url.pathname));
  } catch {
    return undefined;
  }
  if (!res) return undefined;
  return {
    slug: res[1],
    refWithPath: res[4],
  };
}

export function dealConfigReference(config) {
  const result = cloneDeep(config);
  let referenceList = [];
  const referenceMap = new Map();
  const traverse = (data, paths = []) => {
    if (!isObjectLike(data)) return;
    Object.keys(data).forEach((key) => {
      const value = data[key];
      if (isReference(value)) {
        const self = new ReferenceType([...paths, key]);
        const refInfo = { ref: value, self };
        referenceList.push(refInfo);
        referenceMap.set(self.hash, refInfo);
      } else if (isObjectLike(value)) {
        traverse(value, [...paths, key]);
      }
    });
  };
  traverse(config, []);
  let deep = 0;
  while (referenceList.length > 0) {
    deep += 1;
    if (deep > REFERENCE_MAX_DEEP) {
      throw new Error(`The maximum nesting depth for custom tag references is ${REFERENCE_MAX_DEEP} levels.`);
    }
    referenceList = referenceList
      .filter((item) => {
        const refInfo = referenceMap.get(item.ref.hash);
        if (refInfo) return true;
        setPath(result, item.self.paths, getPath(result, item.ref.paths));
        return false;
      })
      .map((item) => ({
        ...item,
        ref: referenceMap.get(item.ref.hash).ref,
      }));
  }
  return result;
}

export class CnbConfig {
  constructor(slug, ref, fetcher, siteHost = resolveSiteHost()) {
    this.curSlug = slug;
    this.curRef = ref;
    this.fetcher = fetcher;
    this.siteHost = normalizeTokenHost(siteHost);
    this.loadTimes = 0;
    this.useFileCache = new Set();
    this.fileCache = new Map();
  }

  // 先固定来源提交，再按该提交读取内容，避免分支推进时内容与提交不一致
  async getFile(filePath, origin) {
    let slug = origin.slug;
    let ref = origin.ref;
    let refWithPath = '';
    const parseRes = parseGitResource(filePath, this.siteHost);
    if (parseRes) {
      ({ slug, refWithPath } = parseRes);
    }
    const cacheKey = refWithPath
      ? ['url', slug, refWithPath].join('|')
      : [slug, ref, filePath].join('|');
    if (!this.fileCache.has(cacheKey)) {
      if (slug && slug !== this.curSlug) {
        const visibility = await this.fetcher.getRepoVisibility(slug);
        if (visibility === 'Secret') {
          throw new Error(`Unable to reference the keystore file: ${filePath} in the include statement.`);
        }
      }
      let file;
      let commitSha;
      if (refWithPath) {
        file = await this.fetcher.getFileByRefWithPath(slug, refWithPath);
        if (file) {
          commitSha = file.commitSha || (await this.fetcher.getCommitSha(slug, file.ref || ref));
        }
      } else {
        commitSha = await this.fetcher.getCommitSha(slug, ref);
        file = await this.fetcher.getFileByRef(slug, commitSha || ref, filePath);
      }
      if (!file) {
        throw new Error(
          `Failed to load file ${filePath}.\nPlease check if the file exists and has proper access permissions.`
        );
      }
      this.fileCache.set(cacheKey, {
        content: file.content,
        blobSha: file.blobSha || file.sha,
        sha: commitSha,
        path: file.path,
        slug,
        ref: commitSha || file.ref || ref
      });
    }
    return this.fileCache.get(cacheKey);
  }

  // 读取一个 include 项；返回 null 表示该项不产生配置
  async loadInclude(includeConfig, origin) {
    let file = includeConfig;
    file =
      typeof file === 'string'
        ? { path: file, ignoreError: false, config: undefined }
        : file;
    if (!isObjectLike(file)) return null;
    const { ignoreError, path: filePath, config } = file;
    if (config) return { config, origin };
    if (!filePath) {
      throw new Error('The include path cannot be empty.');
    }
    // 和 ci 保持一致，非 yaml 文件不去加载解析；URL 只看解析出的路径
    const parsedUrl = parseGitResource(filePath, this.siteHost);
    const pathForExt = parsedUrl ? parsedUrl.refWithPath : filePath;
    if (!pathForExt.endsWith('.yaml') && !pathForExt.endsWith('.yml')) {
      return null;
    }
    // 必须在发起拉取前同步占坑：并行拉取下，拉取后再查重会双双通过，配置重复 concat
    const includeKey = [origin.slug, origin.ref, filePath].join('|');
    if (this.useFileCache.has(includeKey)) {
      console.warn(`The file ${includeKey} has been included before.`);
      return null;
    }
    this.loadTimes += 1;
    if (this.loadTimes > MAX_INCLUDE_NUM) {
      throw new Error(`Supports including up to ${MAX_INCLUDE_NUM} configuration files at most.`);
    }
    let useFileKey;
    try {
      this.useFileCache.add(includeKey);
      const getFileRes = await this.getFile(filePath, origin);
      // 去重按来源仓库、解析后的提交和路径；拿不到提交时退回 ref，不同 ref 下的相同 blob 不是同一来源
      const source = getFileRes.sha || `ref:${getFileRes.ref}`;
      useFileKey = [getFileRes.slug, source, getFileRes.path].join('|');
      if (useFileKey !== includeKey && this.useFileCache.has(useFileKey)) {
        console.warn(`The file ${useFileKey} has been included before.`);
        return null;
      }
      this.useFileCache.add(useFileKey);
      return {
        config: parseYaml(getFileRes.content),
        origin: { slug: getFileRes.slug, ref: getFileRes.ref }
      };
    } catch (e) {
      // ignoreError 只覆盖本层文件的读取与解析
      this.useFileCache.delete(includeKey);
      if (useFileKey) this.useFileCache.delete(useFileKey);
      if (ignoreError) {
        console.error(e.message || e);
        return null;
      }
      throw e;
    }
  }

  // 展开一个已读取的配置：子级错误正常向上传递，不受父级 ignoreError 影响
  async expandEntry(entry) {
    if (!entry) return {};
    const { config, origin } = entry;
    const include = isObjectLike(config) && hasOwn(config, 'include') ? config.include : undefined;
    if (include && !Array.isArray(include)) {
      throw new Error('The include parameter needs to be an array.');
    }
    const otherConfig = {};
    if (isObjectLike(config)) {
      for (const key of Object.keys(config)) {
        if (key !== 'include') setOwn(otherConfig, key, config[key]);
      }
    }
    const includeResults = await this.expandIncludes(include ?? [], origin);
    // 与后端一致：每层都是先合并被引入的配置，再由自身配置覆盖
    return [...includeResults, otherConfig].reduce((a, b) => mergeWith(a, b), {});
  }

  // 同层文件全部读取并去重完成后才向下一层递归，展开顺序不随请求完成时序变化
  async expandIncludes(include, origin) {
    const loaded = await Promise.all(include.map((item) => this.loadInclude(item, origin)));
    return Promise.all(loaded.map((entry) => (entry ? this.expandEntry(entry) : {})));
  }

  async parseConfig(content) {
    this.loadTimes = 0;
    try {
      const config = parseYaml(content);
      const parseRes = dealConfigReference(
        await this.expandEntry({ config, origin: { slug: this.curSlug, ref: this.curRef } })
      );
      const result = {};
      Object.keys(parseRes)
        .filter((key) => !key.startsWith('.'))
        .forEach((key) => {
          setOwn(result, key, parseRes[key]);
        });
      return yaml.dump(JSON.parse(JSON.stringify(result)));
    } catch (e) {
      throw new Error(e.message);
    }
  }
}

const execFileAsync = promisify(execFile);

// 限制同时运行的 cnb 子进程数，include 很多时避免瞬时内存和请求突发
const CLI_CONCURRENCY = 8;

export function createLimiter(max) {
  let active = 0;
  const queue = [];
  const next = () => {
    if (active >= max || queue.length === 0) return;
    active += 1;
    const { task, resolve, reject } = queue.shift();
    task().then(resolve, reject).finally(() => {
      active -= 1;
      next();
    });
  };
  return (task) =>
    new Promise((resolve, reject) => {
      queue.push({ task, resolve, reject });
      next();
    });
}

const limitCli = createLimiter(CLI_CONCURRENCY);

async function runCnbCli(args) {
  const bin = process.env.CNB_BIN || 'cnb';
  let stdout;
  try {
    ({ stdout } = await limitCli(() =>
      execFileAsync(bin, [...args, '-v'], {
        encoding: 'utf8',
        maxBuffer: 64 * 1024 * 1024,
      })
    ));
  } catch (e) {
    const detail = `${e.stderr || ''}${e.stdout || ''}${e.message || ''}`.trim();
    throw new Error(`执行 cnb 命令失败：${detail}`);
  }
  try {
    return JSON.parse(stdout);
  } catch {
    throw new Error(`cnb 输出无法解析为 JSON：${stdout.slice(0, 200)}`);
  }
}

export function createCliFetcher({ run = runCnbCli } = {}) {
  const refCache = new Map();
  const visibilityCache = new Map();

  const getFileByRef = async (slug, ref, path) => {
    const args = ['git', 'get-content', '--repo', slug, '--file-path', path];
    if (ref) args.push('--ref', ref);
    const resp = await run(args);
    if (resp?.status !== 200 || !resp.data) return undefined;
    const data = resp.data;
    // 目录等非文件响应不算加载成功
    if ((data.type && data.type !== 'blob') || typeof data.content !== 'string') return undefined;
    return {
      content: Buffer.from(data.content, data.encoding || 'base64').toString('utf8'),
      sha: data.sha || '',
      path: data.path || '',
    };
  };

  const commitCache = new Map();
  const getCommitSha = (slug, ref) => {
    const key = `${slug}|${ref}`;
    if (!commitCache.has(key)) {
      const pending = (async () => {
        try {
          const resp = await run(['git', 'get-commit', '--repo', slug, '--ref', ref]);
          return resp?.status === 200 ? resp.data?.sha : undefined;
        } catch {
          return undefined;
        }
      })();
      commitCache.set(key, pending);
    }
    return commitCache.get(key);
  };

  // 选定 ref 后，文件缺失不能再换到别的 ref。
  const getFileByRefWithPath = async (slug, refWithPath) => {
    const parts = refWithPath.split('/');
    for (let i = parts.length - 1; i >= 1; i -= 1) {
      const ref = parts.slice(0, i).join('/');
      const commitSha = await getCommitSha(slug, ref);
      if (!commitSha) continue;
      const path = parts.slice(i).join('/');
      const file = await getFileByRef(slug, commitSha, path);
      if (!file) return undefined;
      refCache.set(`${slug}|${refWithPath}`, ref);
      return { content: file.content, blobSha: file.sha, path: file.path, ref, commitSha };
    }
    return undefined;
  };

  const resolveRef = async (slug, refWithPath) => {
    const key = `${slug}|${refWithPath}`;
    if (refCache.has(key)) return refCache.get(key);
    try {
      const file = await getFileByRefWithPath(slug, refWithPath);
      return file?.ref;
    } catch {
      return undefined;
    }
  };

  const getRepoVisibility = async (slug) => {
    if (visibilityCache.has(slug)) return visibilityCache.get(slug);
    let visibility;
    try {
      const resp = await run(['repositories', 'get-by-id', '--repo', slug]);
      if (resp?.status === 200) visibility = resp.data?.visibility_level;
    } catch {
      visibility = undefined;
    }
    visibilityCache.set(slug, visibility);
    return visibility;
  };

  const getDefaultBranch = async (slug) => {
    const resp = await run(['git', 'get-head', '--repo', slug]);
    return resp?.status === 200 ? resp.data?.name : undefined;
  };

  return { getFileByRef, getFileByRefWithPath, resolveRef, getCommitSha, getRepoVisibility, getDefaultBranch };
}

const USAGE = `用法: node scripts/expand-cnb-yml.mjs [--repo <组织/仓库>] [--ref <分支>] [--path <.cnb.yml>]

展开 .cnb.yml 的 include 与 !reference，把完整配置输出到标准输出。
文件按当前登录 cnb 的个人权限加载（跨仓库 include 也一样），未处理 allow_ 系列属性。
只做静态展开，不解析变量、分支/事件命中与插件默认参数；结果与预期不符时以 CNB 官方文档为准，
最终以流水线实际配置为准。

选项:
  --repo <slug>  仓库路径，默认取环境变量 CNB_REPO_SLUG
  --ref <ref>    分支/标签/提交；未显式指定 --repo 时默认取 CNB_BRANCH，否则取仓库默认分支
  --path <path>  配置文件路径，默认 .cnb.yml
  -h, --help     显示帮助`;

function parseArgs(argv) {
  const opts = { repo: '', ref: '', path: '.cnb.yml', help: false };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '-h' || arg === '--help') opts.help = true;
    else if (arg === '--repo' || arg === '-r') opts.repo = argv[(i += 1)];
    else if (arg === '--ref') opts.ref = argv[(i += 1)];
    else if (arg === '--path') opts.path = argv[(i += 1)];
    else throw new Error(`未知参数：${arg}`);
  }
  return opts;
}

export async function main(argv = process.argv.slice(2)) {
  const opts = parseArgs(argv);
  if (opts.help) {
    console.log(USAGE);
    return;
  }
  const repoFromEnv = !opts.repo;
  const repo = opts.repo || process.env.CNB_REPO_SLUG || '';
  if (!repo) {
    throw new Error('缺少 --repo（也可用环境变量 CNB_REPO_SLUG 指定）');
  }
  const fetcher = createCliFetcher();
  // CNB_BRANCH 是当前工作区的分支，只在仓库也来自当前工作区（CNB_REPO_SLUG）时才可用
  let ref = opts.ref || (repoFromEnv ? process.env.CNB_BRANCH || '' : '');
  if (!ref) {
    ref = await fetcher.getDefaultBranch(repo);
    if (!ref) throw new Error(`无法获取仓库 ${repo} 的默认分支，请用 --ref 指定`);
  }
  // 根文件同样固定到提交
  ref = (await fetcher.getCommitSha(repo, ref)) || ref;
  const rootFile = await fetcher.getFileByRef(repo, ref, opts.path);
  if (!rootFile) {
    throw new Error(
      `Failed to load file ${opts.path}.\nPlease check if the file exists and has proper access permissions.`
    );
  }
  const config = new CnbConfig(repo, ref, fetcher);
  const out = await config.parseConfig(rootFile.content);
  process.stdout.write(out.endsWith('\n') ? out : `${out}\n`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(e?.message || e);
    process.exit(1);
  });
}
