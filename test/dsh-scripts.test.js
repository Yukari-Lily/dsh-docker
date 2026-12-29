'use strict'
const { describe, it } = require('node:test')
const assert = require('node:assert/strict')
const { execFileSync, spawnSync } = require('node:child_process')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')

const NEWEST_SCRIPT = path.join(__dirname, '..', 'docker', 'newest-version.js')
const CHECK_TREE_SCRIPT = path.join(__dirname, '..', 'docker', 'check-dsh-tree.js')
const { cmp, isValidSemver, matchChannel, pickNewest } = require(NEWEST_SCRIPT)
const { checkTree } = require(CHECK_TREE_SCRIPT)

function withTempDir(fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-test-'))
  try {
    fn(dir)
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

function writeJson(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file, JSON.stringify(data), 'utf8')
}

function writeFile(file, content = '') {
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file, content, 'utf8')
}

describe('newest-version.js', () => {
  it('validates semver strings strictly', () => {
    assert.equal(isValidSemver('1.2.3'), true)
    assert.equal(isValidSemver('0.3.0-rc.1-hotfix.2+abc.1'), true)
    assert.equal(isValidSemver('v1.2.3'), false)
    assert.equal(isValidSemver('1.2'), false)
    assert.equal(isValidSemver('nightly'), false)
    assert.equal(isValidSemver(''), false)
  })

  it('compares core versions, prereleases, hyphens, and build metadata', () => {
    assert.ok(cmp('0.10.0', '0.9.9') > 0)
    assert.ok(cmp('1.0.0', '1.0.0-rc.1') > 0)
    assert.ok(cmp('1.0.0-rc.10', '1.0.0-rc.2') > 0)
    assert.ok(cmp('1.0.0-rc.1-hotfix.2', '1.0.0-rc.1-hotfix.1') > 0)
    assert.ok(cmp('1.0.0-rc.1-hotfix.1', '1.0.0-rc.1') > 0)
    assert.ok(cmp('1.0.0-alpha', '1.0.0-1') > 0)
    assert.equal(cmp('1.0.0+build.1', '1.0.0+build.2'), 0)
  })

  it('filters channels accurately and rejects unknown channels', () => {
    const versions = ['0.2.0', '0.3.0-alpha.1', '0.3.0-beta.2', '0.3.0-rc.1', '0.3.0-rc.2-hotfix.1', 'invalid']
    assert.equal(pickNewest(versions, 'stable'), '0.2.0')
    assert.equal(pickNewest(versions, 'rc'), '0.3.0-rc.2-hotfix.1')
    assert.equal(pickNewest(versions, 'beta'), '0.3.0-rc.2-hotfix.1')
    assert.equal(pickNewest(['0.2.0', '0.3.0-alpha.1', '0.3.0-beta.1'], 'beta'), '0.3.0-beta.1')
    assert.equal(pickNewest(['0.2.0', '0.3.0-alpha.1'], 'alpha'), '0.3.0-alpha.1')
    assert.equal(pickNewest('0.1.0', 'stable'), '0.1.0')
    assert.equal(pickNewest(['0.3.0-alpha.1'], 'stable'), null)
    assert.equal(matchChannel('0.3.0-rc.1', 'rc'), true)
    assert.throws(() => pickNewest(versions, 'stab'), /未知通道/)
    assert.throws(() => matchChannel('0.3.0', 'canary'), /未知通道/)
  })

  it('supports CLI JSON stdin (array and single string) and rejects invalid channels', () => {
    const outArray = execFileSync(process.execPath, [NEWEST_SCRIPT, 'rc'], {
      input: JSON.stringify(['0.3.0', '0.3.1-rc.1', '0.3.1-alpha.9']),
      encoding: 'utf8',
    })
    assert.equal(outArray.trim(), '0.3.1-rc.1')

    const outSingle = execFileSync(process.execPath, [NEWEST_SCRIPT, 'stable'], {
      input: JSON.stringify('0.3.0'),
      encoding: 'utf8',
    })
    assert.equal(outSingle.trim(), '0.3.0')

    const badChannel = spawnSync(process.execPath, [NEWEST_SCRIPT, 'typo'], {
      input: JSON.stringify(['0.3.0']),
      encoding: 'utf8',
    })
    assert.equal(badChannel.status, 1)
    assert.match(badChannel.stderr, /未知通道/)
  })

  it('supports CLI --compare mode', () => {
    const gt = spawnSync(process.execPath, [NEWEST_SCRIPT, '--compare', '0.3.1', '0.3.0'])
    assert.equal(gt.status, 0)

    const eq = spawnSync(process.execPath, [NEWEST_SCRIPT, '--compare', '0.3.0', '0.3.0'])
    assert.equal(eq.status, 1)

    const lt = spawnSync(process.execPath, [NEWEST_SCRIPT, '--compare', '0.3.0-rc.1', '0.3.0'])
    assert.equal(lt.status, 1)

    const bad = spawnSync(process.execPath, [NEWEST_SCRIPT, '--compare', 'bad', '0.3.0'])
    assert.equal(bad.status, 2)
  })
})

describe('check-dsh-tree.js', () => {
  it('accepts a valid package tree including .node main without extension', () => {
    withTempDir((dir) => {
      writeJson(path.join(dir, 'package.json'), {
        name: '@deepseek-ai/dsh',
        dependencies: { foo: '^1.0.0', '@scope/bar': '^1.0.0' },
      })
      writeFile(path.join(dir, 'lib', 'bin.js'))
      writeJson(path.join(dir, 'node_modules', 'foo', 'package.json'), {
        name: 'foo',
        main: './index',
      })
      writeFile(path.join(dir, 'node_modules', 'foo', 'index.js'))
      writeJson(path.join(dir, 'node_modules', '@scope', 'bar', 'package.json'), {
        name: '@scope/bar',
        main: './build/native',
      })
      writeFile(path.join(dir, 'node_modules', '@scope', 'bar', 'build', 'native.node'))

      assert.deepEqual(checkTree(dir), [])
    })
  })

  it('reports missing bin, missing dependency, corrupt manifest, and missing main entry', () => {
    withTempDir((dir) => {
      writeJson(path.join(dir, 'package.json'), {
        name: '@deepseek-ai/dsh',
        dependencies: { missing: '^1.0.0' },
      })
      writeJson(path.join(dir, 'node_modules', 'broken', 'package.json'), {
        name: 'broken',
        main: './lib/nope.js',
      })
      writeFile(path.join(dir, 'node_modules', 'corrupt', 'package.json'), '{bad json')

      const problems = checkTree(dir)
      assert.equal(problems.some((p) => p.includes('lib/bin.js') || p.includes('lib\\bin.js')), true)
      assert.equal(problems.some((p) => p.includes('缺依赖 missing')), true)
      assert.equal(problems.some((p) => p.includes('入口 ./lib/nope.js 不存在')), true)
      assert.equal(problems.some((p) => p.includes('package.json 缺失或损坏')), true)
    })
  })

  it('truncates problem output after 8 items with ellipsis', () => {
    withTempDir((dir) => {
      writeJson(path.join(dir, 'package.json'), { name: '@deepseek-ai/dsh' })
      writeFile(path.join(dir, 'lib', 'bin.js'))
      for (let i = 0; i < 10; i++) {
        writeJson(path.join(dir, 'node_modules', `bad-${i}`, 'package.json'), {
          name: `bad-${i}`,
          main: './missing.js',
        })
      }
      const problems = checkTree(dir)
      assert.equal(problems.length, 9)
      assert.equal(problems[8], '…')
    })
  })

  it('checks symlink entries properly', () => {
    withTempDir((dir) => {
      writeJson(path.join(dir, 'package.json'), { name: '@deepseek-ai/dsh' })
      writeFile(path.join(dir, 'lib', 'bin.js'))
      const goodTarget = path.join(dir, 'target-dir')
      fs.mkdirSync(goodTarget)
      const mods = path.join(dir, 'node_modules')
      fs.mkdirSync(mods, { recursive: true })
      fs.symlinkSync(goodTarget, path.join(mods, 'good-link'), 'junction')
      fs.symlinkSync(path.join(dir, 'does-not-exist'), path.join(mods, 'dead-link'), 'junction')

      const problems = checkTree(dir)
      assert.equal(problems.length, 1)
      assert.match(problems[0], /dead-link.*链接目标不存在/)
    })
  })
})
