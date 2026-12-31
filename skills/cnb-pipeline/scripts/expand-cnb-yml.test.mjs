import { describe, expect, test } from 'bun:test';
import * as yaml from './vendor-js-yaml.mjs';
import {
  CnbConfig,
  MAX_INCLUDE_NUM,
  ReferenceType,
  createCliFetcher,
  createLimiter,
  dealConfigReference,
  mergeWith,
  parseGitResource,
  resolveSiteHost
} from './expand-cnb-yml.mjs';

function createFetcher({ files = {}, resolveRefs = {}, visibility = {}, commits = {} } = {}) {
  const calls = [];
  return {
    calls,
    async getFileByRef(slug, ref, path) {
      calls.push({ slug, ref, path });
      const file = files[`${slug}|${ref}|${path}`] ?? files[path];
      if (file?.delay) await new Promise((resolve) => setTimeout(resolve, file.delay));
      return file
        ? { content: file.content, sha: file.sha ?? '', path: file.path ?? path }
        : undefined;
    },
    async getFileByRefWithPath(slug, refWithPath) {
      calls.push({ slug, refWithPath });
      const file = files[`${slug}|${refWithPath}`] ?? files[refWithPath];
      if (!file) return undefined;
      return {
        content: file.content,
        sha: file.sha ?? '',
        path: file.path ?? refWithPath,
        ref: resolveRefs[`${slug}|${refWithPath}`] ?? resolveRefs[refWithPath],
      };
    },
    async resolveRef(slug, refWithPath) {
      return resolveRefs[`${slug}|${refWithPath}`] ?? resolveRefs[refWithPath];
    },
    async getCommitSha(slug, ref) {
      return commits[`${slug}|${ref}`];
    },
    async getRepoVisibility(slug) {
      return visibility[slug];
    },
  };
}

async function rejectionMessage(promise) {
  try {
    await promise;
  } catch (e) {
    return e.message;
  }
  throw new Error('expected promise to reject');
}

describe('cnb config', () => {
  test('include 文件数超限', async () => {
    const fetcher = createFetcher({
      files: {},
    });
    fetcher.getFileByRef = async (slug, ref, path) => ({
      content: '',
      sha: '',
      path,
    });
    const config = new CnbConfig('tom-group/tom-repo', 'main', fetcher, 'cnb.cool');
    const content = `
include:
${[...new Array(MAX_INCLUDE_NUM + 1)].map((_, index) => `  - tmp-${index}.yml`).join('\n')}
`;
    expect(await rejectionMessage(config.parseConfig(content))).toBe(
      `Supports including up to ${MAX_INCLUDE_NUM} configuration files at most.`
    );
  });

  // 配额只统计真正去加载文件的条目，内联 config、非 yaml 文件不占名额
  test('内联 config、非 yaml 文件不占 include 配额', async () => {
    const fetcher = createFetcher();
    fetcher.getFileByRef = async (slug, ref, path) => ({
      content: '',
      sha: '',
      path,
    });
    const config = new CnbConfig('tom-group/tom-repo', 'main', fetcher, 'cnb.cool');
    const inline = [...new Array(MAX_INCLUDE_NUM + 5)]
      .map((_, index) => `  - config:\n      inline-${index}: ${index}`)
      .join('\n');
    const content = `include:\n${inline}\n  - env.txt\n  - tmp.yml\n`;
    expect(await config.parseConfig(content)).toContain('inline-0');
  });

  // 与 CI 实际执行口径对齐：重复引用不占 include 配额，不应误报超限
  test('重复引用同一文件不占 include 配额', async () => {
    const fetcher = createFetcher();
    fetcher.getFileByRef = async (slug, ref, path) => {
      fetcher.calls.push({ path });
      return { content: `unique-${path}: 1`, sha: 'sha-1', path };
    };
    const config = new CnbConfig('dup-group/dup-repo', 'main', fetcher, 'cnb.cool');
    const files = [...new Array(MAX_INCLUDE_NUM)]
      .map((_, index) => `  - dup-quota-${index}.yml`)
      .join('\n');
    const content = `include:\n${files}\n  - dup-quota-0.yml\n`;
    expect(await config.parseConfig(content)).toBeDefined();
    expect(fetcher.calls).toHaveLength(MAX_INCLUDE_NUM);
  });

  // 同层并行拉取同一文件只应加载一次，配置不重复 concat
  test('同层重复引用只拉取一次，配置不翻倍', async () => {
    const fetcher = createFetcher();
    fetcher.getFileByRef = async (slug, ref, path) => {
      fetcher.calls.push({ path });
      return { content: 'stages:\n  - name: dup\n', sha: 'sha-1', path };
    };
    const config = new CnbConfig('dup-group/dup-repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(await config.parseConfig('include:\n  - dup-same.yml\n  - dup-same.yml\n'));
    expect(fetcher.calls).toHaveLength(1);
    expect(result.stages).toHaveLength(1);
  });

  // 失败回滚 SHA 层 key：ignoreError 吞掉错误后，再按 ignoreError:false 引用同一文件必须暴露真实错误
  test('解析失败后回滚缓存，后续引用同一文件不会被静默丢弃', async () => {
    const fetcher = createFetcher();
    fetcher.getFileByRef = async (slug, ref, path) => ({
      content: 'invalid: [unclosed',
      sha: 'sha-rb',
      path,
    });
    const config = new CnbConfig('rb-group/rb-repo', 'main', fetcher, 'cnb.cool');
    expect(
      await config.parseConfig('include:\n  - path: rb-rollback.yml\n    ignoreError: true\n')
    ).toBeDefined();
    const message = await rejectionMessage(
      config.parseConfig('include:\n  - rb-rollback.yml\n')
    );
    expect(message).toContain('unexpected end of the stream');
  });

  test('merge config', async () => {
    const url = 'https://cnb.cool/test-group1/test-git-1/-/blob/main/tmp1.yml';
    const fetcher = createFetcher({
      files: {
        './tmp1.yml': {
          sha: 'sha1',
          path: '1.yml',
          content: `
.push:
  stages:
    - name: $CNB_BRANCH
      script: echo $CNB_BRANCH
    - name: 1
      script: echo 1
`,
        },
        [`test-group1/test-git-1|main/tmp1.yml`]: {
          sha: 'sha2',
          path: '2.yml',
          content: `
main:
  push:
    test3:
      stages:
        - name: echo tmp
          script: echo tmp
`,
        },
      },
      resolveRefs: { [`test-group1/test-git-1|main/tmp1.yml`]: 'main' },
      visibility: { 'test-group1/test-git-1': 'Public' },
    });
    const config = new CnbConfig('tom-group/tom-repo', 'main', fetcher, 'cnb.cool');
    const content = `
include:
  - ./tmp1.yml
  - ${url}
main:
  push:
    test1:
      imports: env.yml
      name: test$test_name
      env:
        MY_ENV: 你很利害么
      stages:
        - name: $CNB_BRANCH
          script: echo $CNB_BRANCH
        - name: $CNB_EVENT 1
          script: echo $CNB_EVENT
    test2:
      stages: !reference [.push, stages]
`;
    const result = await config.parseConfig(content);
    expect(yaml.load(result)).toEqual(
      yaml.load(`
main:
  push:
    test1:
      imports: env.yml
      name: test$test_name
      env:
        MY_ENV: 你很利害么
      stages:
        - name: $CNB_BRANCH
          script: echo $CNB_BRANCH
        - name: $CNB_EVENT 1
          script: echo $CNB_EVENT
    test2:
      stages:
        - name: $CNB_BRANCH
          script: echo $CNB_BRANCH
        - name: 1
          script: echo 1
    test3:
      stages:
        - name: echo tmp
          script: echo tmp
      `)
    );
  });

  test('嵌套 include：被引入文件先合并，自身配置覆盖，数组按 base → a 拼接', async () => {
    const fetcher = createFetcher({
      files: {
        'a.yml': {
          sha: 'sha-a',
          path: 'a.yml',
          content: `
include:
  - base.yml
p:
  image: from-a
  stages:
    - name: a
`,
        },
        'base.yml': {
          sha: 'sha-base',
          path: 'base.yml',
          content: `
p:
  image: from-base
  stages:
    - name: base
`,
        },
      },
    });
    const config = new CnbConfig('g/r', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(await config.parseConfig('include:\n  - a.yml\n'));
    expect(result.p.image).toBe('from-a');
    expect(result.p.stages.map((s) => s.name)).toEqual(['base', 'a']);
  });

  test('非本站域名的 URL 不按 Git 资源解析', () => {
    expect(parseGitResource('https://example.com/g/r/-/blob/main/x.yml', 'cnb.cool')).toBeUndefined();
    expect(parseGitResource('https://cnb.cool/g/r/-/blob/main/x.yml', 'cnb.cool')).toEqual({
      slug: 'g/r',
      refWithPath: 'main/x.yml',
    });
    // 只匹配实际站点，不做多站点并集
    expect(parseGitResource('https://cnb.woa.com/g/r/-/blob/main/x.yml', 'cnb.cool')).toBeUndefined();
    expect(parseGitResource('https://cnb.woa.com/g/r/-/blob/main/x.yml', 'cnb.woa.com')).toEqual({
      slug: 'g/r',
      refWithPath: 'main/x.yml',
    });
  });

  test('resolveSiteHost 跟随 CLI 的站点选择规则', () => {
    // 环境变量 token 场景：走 CNB_API_ENDPOINT
    expect(
      resolveSiteHost({
        env: { CNB_TOKEN: 't', CNB_API_ENDPOINT: 'https://api.cnb.woa.com' },
        auths: { 'cnb.cool': { login_host: 'https://api.cnb.cool' } },
        remoteHosts: ['cnb.cool']
      })
    ).toBe('cnb.woa.com');
    // 仅 OAuth 登录态：按 git remote / 端点选登录态，再用其 login_host
    expect(
      resolveSiteHost({
        env: {},
        auths: { 'cnb.woa.com': { login_host: 'https://api.cnb.woa.com' } },
        remoteHosts: ['cnb.woa.com']
      })
    ).toBe('cnb.woa.com');
    // remote 没命中时回退到 endpoint host 对应的登录态
    expect(
      resolveSiteHost({
        env: { CNB_API_ENDPOINT: 'https://api.cnb.cool' },
        auths: { 'cnb.cool': { login_host: 'https://api.cnb.cool' } },
        remoteHosts: []
      })
    ).toBe('cnb.cool');
    // 无 token 环境变量、无登录态时走默认端点
    expect(resolveSiteHost({ env: {}, auths: {}, remoteHosts: [] })).toBe('cnb.cool');
  });

  test('跨仓库嵌套 include 沿用来源仓库和 ref', async () => {
    const url = 'https://cnb.cool/remote/repo/-/blob/main/a.yml';
    const fetcher = createFetcher({
      files: {
        'remote/repo|main/a.yml': {
          sha: 'sha-a',
          path: 'a.yml',
          content: 'include:\n  - b.yml\np:\n  image: from-a\n',
        },
        'remote/repo|main|b.yml': {
          sha: 'sha-b-remote',
          path: 'b.yml',
          content: 'p:\n  image: from-b-remote\n',
        },
        'root/repo|main|b.yml': {
          sha: 'sha-b-root',
          path: 'b.yml',
          content: 'p:\n  image: from-b-root\n',
        },
      },
      resolveRefs: { 'remote/repo|main/a.yml': 'main' },
      visibility: { 'remote/repo': 'Public' },
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(await config.parseConfig(`include:\n  - ${url}\n`));
    expect(result.p.image).toBe('from-a');
    expect(fetcher.calls.some((call) => call.path === 'b.yml' && call.slug === 'remote/repo')).toBe(true);
    expect(fetcher.calls.some((call) => call.path === 'b.yml' && call.slug === 'root/repo')).toBe(false);
  });

  test('不同仓库的同路径同内容文件都保留', async () => {
    const content = 'p:\n  stages:\n    - name: item\n';
    const fetcher = createFetcher({
      files: {
        'r1|main/x.yml': { sha: 'same-sha', path: 'x.yml', content },
        'r2|main/x.yml': { sha: 'same-sha', path: 'x.yml', content },
      },
      resolveRefs: {
        'r1|main/x.yml': 'main',
        'r2|main/x.yml': 'main',
      },
      visibility: { r1: 'Public', r2: 'Public' },
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig(
        'include:\n  - https://cnb.cool/r1/-/blob/main/x.yml\n  - https://cnb.cool/r2/-/blob/main/x.yml\n'
      )
    );
    expect(result.p.stages.map((s) => s.name)).toEqual(['item', 'item']);
  });

  test('内联 config 中的 include 也会递归展开', async () => {
    const fetcher = createFetcher({
      files: {
        'z.yml': {
          sha: 'sha-z',
          path: 'z.yml',
          content: 'p:\n  image: from-z\n  stages:\n    - name: z\n',
        },
      },
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig(
        'include:\n  - config:\n      include:\n        - z.yml\n      p:\n        image: from-inline\n'
      )
    );
    expect(result.include).toBeUndefined();
    expect(result.p.image).toBe('from-inline');
    expect(result.p.stages.map((s) => s.name)).toEqual(['z']);
    expect(fetcher.calls).toHaveLength(1);
  });

  test('include 提供数组、自身提供对象时保留数组', async () => {
    const fetcher = createFetcher({
      files: {
        'inc.yml': {
          sha: 'sha-inc',
          path: 'inc.yml',
          content: 'main:\n  push:\n    - stages:\n        - name: inc\n',
        },
      },
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig(
        'include:\n  - inc.yml\nmain:\n  push:\n    named:\n      stages: []\n'
      )
    );
    expect(Array.isArray(result.main.push)).toBe(true);
    expect(result.main.push[0].stages[0].name).toBe('inc');
  });

  test('合并不读写原型链属性，也不受 __proto__ 污染', () => {
    const proto = { shared: { a: 1 } };
    const target = Object.create(proto);
    mergeWith(target, { shared: { b: 2 } });
    expect(proto.shared).toEqual({ a: 1 });
    expect(Object.prototype.hasOwnProperty.call(target, 'shared')).toBe(true);
    expect(target.shared).toEqual({ b: 2 });

    const payload = JSON.parse('{"__proto__":{"polluted":1}}');
    const pollutedTarget = {};
    mergeWith(pollutedTarget, payload);
    expect({}.polluted).toBeUndefined();
    expect(Object.prototype.hasOwnProperty.call(pollutedTarget, '__proto__')).toBe(true);

    const inherited = Object.create({ isReference: true });
    inherited.a = 1;
    expect(dealConfigReference({ x: inherited })).toEqual({ x: { a: 1 } });

    const ref = { a: 1, b: new ReferenceType(['__proto__', 'polluted']) };
    expect(dealConfigReference(ref).b).toBeUndefined();
    expect({}.polluted).toBeUndefined();
  });

  test('路径拼起来相同但实际不同的引用不互相覆盖', async () => {
    const fetcher = createFetcher();
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig(`
tpl: {from: target}
other: {from: collided}
a:
  b: !reference [tpl]
a-b: !reference [other]
foo: !reference [a, b]
`)
    );
    expect(result.foo).toEqual({ from: 'target' });
  });

  test('同仓库不同分支的同内容模板不互相去重，子文件在各自提交上读取', async () => {
    const base = 'include:\n  - child.yml\n';
    const fetcher = createFetcher({
      files: {
        'g/r|branch-a/base.yml': { sha: 'same-blob', path: 'base.yml', content: base },
        'g/r|branch-b/base.yml': { sha: 'same-blob', path: 'base.yml', content: base },
        'g/r|branch-a|base.yml': { sha: 'same-blob', path: 'base.yml', content: base },
        'g/r|branch-b|base.yml': { sha: 'same-blob', path: 'base.yml', content: base },
        'g/r|branch-a|child.yml': { sha: 'c-a', path: 'child.yml', content: 'p:\n  stages:\n    - name: a\n' },
        'g/r|branch-b|child.yml': { sha: 'c-b', path: 'child.yml', content: 'q:\n  stages:\n    - name: b\n' },
        // 子文件按解析后的提交读取
        'g/r|commit-a|child.yml': { sha: 'c-a', path: 'child.yml', content: 'p:\n  stages:\n    - name: a\n' },
        'g/r|commit-b|child.yml': { sha: 'c-b', path: 'child.yml', content: 'q:\n  stages:\n    - name: b\n' },
      },
      resolveRefs: { 'g/r|branch-a/base.yml': 'branch-a', 'g/r|branch-b/base.yml': 'branch-b' },
      commits: {
        'g/r|branch-a': 'commit-a',
        'g/r|branch-b': 'commit-b'
      }
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig(
        'include:\n  - https://cnb.cool/g/r/-/blob/branch-a/base.yml\n  - https://cnb.cool/g/r/-/blob/branch-b/base.yml\n'
      )
    );
    expect(result.p.stages[0].name).toBe('a');
    expect(result.q.stages[0].name).toBe('b');
    expect(fetcher.calls.filter((call) => call.path === 'child.yml').map((call) => call.ref)).toEqual([
      'commit-a',
      'commit-b'
    ]);
  });

  test('URL 带查询串或行锚点时仍按路径读取', async () => {
    const fetcher = createFetcher({
      files: {
        'remote/repo|main/ci.yml': { sha: 'sha-ci', path: 'ci.yml', content: 'p:\n  image: ci\n' }
      },
      resolveRefs: { 'remote/repo|main/ci.yml': 'main' }
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig('include:\n  - https://cnb.cool/remote/repo/-/blob/main/ci.yml?x=1#L1\n')
    );
    expect(result.p.image).toBe('ci');
  });

  test('父级 ignoreError 不吞掉子级 include 的错误', async () => {
    const fetcher = createFetcher({
      files: {
        'parent.yml': { sha: 'sha-p', path: 'parent.yml', content: 'include:\n  - child-missing.yml\np:\n  image: parent\n' }
      }
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const message = await rejectionMessage(
      config.parseConfig('include:\n  - path: parent.yml\n    ignoreError: true\n')
    );
    expect(message).toContain('Failed to load file child-missing.yml');
  });

  test('目录等非文件响应不算加载成功，空文件仍算', async () => {
    const fetcher = createCliFetcher({
      run: async (args) => {
        const path = args[args.indexOf('--file-path') + 1];
        if (path === 'dir.yml') return { status: 200, data: { type: 'tree' } };
        return { status: 200, data: { type: 'blob', encoding: 'base64', content: '', sha: 's' } };
      }
    });
    expect(await fetcher.getFileByRef('g/r', 'main', 'dir.yml')).toBeUndefined();
    expect(await fetcher.getFileByRef('g/r', 'main', 'empty.yml')).toEqual({ content: '', sha: 's', path: '' });
  });

  test('同层去重先于递归，展开顺序不随请求完成时序变化', async () => {
    const shared = 'stages:\n  - name: shared\n';
    const fetcher = createFetcher({
      files: {
        // parent 读取慢于同层的 URL shared
        'root/repo|main|parent.yml': { sha: 'p', path: 'parent.yml', content: 'include:\n  - shared.yml\nstages:\n  - name: parent\n', delay: 20 },
        'root/repo|c1|parent.yml': { sha: 'p', path: 'parent.yml', content: 'include:\n  - shared.yml\nstages:\n  - name: parent\n', delay: 20 },
        'root/repo|main/shared.yml': { sha: 's', path: 'shared.yml', content: shared },
        'root/repo|c1|shared.yml': { sha: 's', path: 'shared.yml', content: shared }
      },
      resolveRefs: { 'root/repo|main/shared.yml': 'main' },
      commits: { 'root/repo|main': 'c1' }
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig(
        'include:\n  - parent.yml\n  - https://cnb.cool/root/repo/-/blob/main/shared.yml\n'
      )
    );
    expect(result.stages.map((s) => s.name)).toEqual(['parent', 'shared']);
  });

  test('include 为空或 null 时视为没有 include', async () => {
    const fetcher = createFetcher({
      files: {
        'inc.yml': { sha: 'i', path: 'inc.yml', content: 'include:\np:\n  image: inc\n' }
      }
    });
    const config = new CnbConfig('root/repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(await config.parseConfig('include:\np:\n  image: root\n'));
    expect(result.p.image).toBe('root');
    const nested = yaml.load(
      await config.parseConfig('include:\n  - inc.yml\n')
    );
    expect(nested.p.image).toBe('inc');
    const inline = yaml.load(
      await config.parseConfig('include:\n  - config:\n      include: null\n      p:\n        image: inline\n')
    );
    expect(inline.p.image).toBe('inline');
  });

  test('引用密钥仓库文件报错', async () => {
    const url = 'https://cnb.cool/secret-group/secret-repo/-/blob/main/x.yml';
    const fetcher = createFetcher({
      files: {
        [`secret-group/secret-repo|main/x.yml`]: {
          sha: 'sha-s',
          path: 'x.yml',
          content: 'a: 1\n',
        },
      },
      visibility: { 'secret-group/secret-repo': 'Secret' },
    });
    const config = new CnbConfig('tom-group/tom-repo', 'main', fetcher, 'cnb.cool');
    const message = await rejectionMessage(config.parseConfig(`include:\n  - ${url}\n`));
    expect(message).toBe(
      `Unable to reference the keystore file: ${url} in the include statement.`
    );
  });

  test('getFileByRefWithPath 按最长的 ref 前缀逐段探测', async () => {
    const calls = [];
    const fetcher = createCliFetcher({
      run: async (args) => {
        const ref = args[args.indexOf('--ref') + 1];
        calls.push([args[1], ref]);
        if (args[1] === 'get-commit') {
          return ref === 'feat/x' ? { status: 200, data: { sha: 'c1' } } : { status: 404 };
        }
        const path = args[args.indexOf('--file-path') + 1];
        if (ref === 'c1' && path === 'dir/a.yml') {
          return {
            status: 200,
            data: {
              encoding: 'base64',
              content: Buffer.from('a: 1\n').toString('base64'),
              sha: 's1',
              path: 'dir/a.yml',
            },
          };
        }
        return { status: 404 };
      },
    });
    const file = await fetcher.getFileByRefWithPath('g/r', 'feat/x/dir/a.yml');
    expect(file.ref).toBe('feat/x');
    expect(file.content).toBe('a: 1\n');
    expect(calls).toEqual([
      ['get-commit', 'feat/x/dir'],
      ['get-commit', 'feat/x'],
      ['get-content', 'c1'],
    ]);
    expect(await fetcher.resolveRef('g/r', 'feat/x/dir/a.yml')).toBe('feat/x');
  });

  test('URL 已选定 ref 后，文件缺失不回退到其他 ref', async () => {
    const calls = [];
    const fetcher = createCliFetcher({
      run: async (args) => {
        const ref = args[args.indexOf('--ref') + 1];
        calls.push([args[1], ref]);
        if (args[1] === 'get-commit') {
          return { status: 200, data: { sha: ref === 'release/stable' ? 'branch-sha' : 'tag-sha' } };
        }
        if (ref === 'tag-sha') {
          return {
            status: 200,
            data: { type: 'blob', content: Buffer.from('version: tag\n').toString('base64'), path: 'stable/build.yml' },
          };
        }
        return { status: 404 };
      },
    });
    const config = new CnbConfig('g/r', 'main', fetcher, 'cnb.cool');
    const url = 'https://cnb.cool/g/r/-/blob/release/stable/build.yml';
    expect(await rejectionMessage(config.parseConfig(`include: [${url}]`))).toContain(`Failed to load file ${url}`);
    expect(calls).toEqual([
      ['get-commit', 'release/stable'],
      ['get-content', 'branch-sha'],
    ]);
  });

  test('同一 ref 的并行 URL 引用共享一次提交查询', async () => {
    let lookups = 0;
    let finishLookup;
    const lookupPending = new Promise((resolve) => { finishLookup = resolve; });
    const fetcher = createCliFetcher({
      run: async (args) => {
        if (args[1] === 'get-commit') {
          const sha = `commit-${++lookups}`;
          await lookupPending;
          return { status: 200, data: { sha } };
        }
        const ref = args[args.indexOf('--ref') + 1];
        const path = args[args.indexOf('--file-path') + 1];
        const content = Buffer.from(`${path}: ${ref}\n`).toString('base64');
        return { status: 200, data: { type: 'blob', content, path } };
      },
    });
    const config = new CnbConfig('g/r', 'main', fetcher, 'cnb.cool');
    const pending = config.parseConfig(`
include:
  - https://cnb.cool/g/r/-/blob/main/a.yml
  - https://cnb.cool/g/r/-/blob/main/b.yml
`);
    finishLookup();
    expect(yaml.load(await pending)).toEqual({ 'a.yml': 'commit-1', 'b.yml': 'commit-1' });
    expect(lookups).toBe(1);
  });

  test('createLimiter 限制并发数，结果按调用顺序返回，失败不阻塞后续任务', async () => {
    const limit = createLimiter(3);
    let active = 0;
    let peak = 0;
    const task = (i) => () =>
      (async () => {
        active += 1;
        peak = Math.max(peak, active);
        await new Promise((resolve) => setTimeout(resolve, 5));
        active -= 1;
        if (i === 4) throw new Error('boom');
        return i;
      })();
    const results = await Promise.allSettled(Array.from({ length: 12 }, (_, i) => limit(task(i))));
    expect(peak).toBe(3);
    expect(results.map((r) => (r.status === 'fulfilled' ? r.value : r.reason.message))).toEqual([
      0, 1, 2, 3, 'boom', 5, 6, 7, 8, 9, 10, 11
    ]);
  });

  test('去掉 . 开头的引用源 key，并按顺序合并数组', async () => {
    const fetcher = createFetcher({
      files: {
        '.ci/a.yml': {
          sha: 'sha-a',
          path: '.ci/a.yml',
          content: 'main:\n  push:\n    - stages:\n        - run:\n            - echo a\n',
        },
      },
    });
    const config = new CnbConfig('tom-group/tom-repo', 'main', fetcher, 'cnb.cool');
    const result = yaml.load(
      await config.parseConfig(`
include:
  - .ci/a.yml
.share: !reference [main, push]
main:
  push:
    - stages:
        - run:
            - echo own
`)
    );
    expect(result['.share']).toBeUndefined();
    expect(result.main.push).toHaveLength(2);
    expect(result.main.push[0].stages[0].run).toEqual(['echo a']);
    expect(result.main.push[1].stages[0].run).toEqual(['echo own']);
  });
});
