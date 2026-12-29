#!/usr/bin/env node
'use strict'
const fs = require('node:fs')

const SEMVER_RE = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/
const VALID_CHANNELS = new Set(['stable', 'rc', 'beta', 'alpha', 'all'])

function isValidSemver(v) {
  return typeof v === 'string' && SEMVER_RE.test(v)
}

function splitSemver(v) {
  const noBuild = v.split('+')[0]
  const dash = noBuild.indexOf('-')
  if (dash === -1) return [noBuild, undefined]
  return [noBuild.slice(0, dash), noBuild.slice(dash + 1)]
}

function cmp(a, b) {
  const [aCore, aPre] = splitSemver(a)
  const [bCore, bPre] = splitSemver(b)
  const an = aCore.split('.').map(Number)
  const bn = bCore.split('.').map(Number)
  for (let i = 0; i < 3; i++) {
    if (an[i] !== bn[i]) return an[i] - bn[i]
  }
  if (aPre === undefined || bPre === undefined) {
    return aPre === bPre ? 0 : aPre === undefined ? 1 : -1
  }
  const A = aPre.split('.')
  const B = bPre.split('.')
  for (let i = 0; i < A.length || i < B.length; i++) {
    if (A[i] === undefined) return -1
    if (B[i] === undefined) return 1
    const aNum = /^\d+$/.test(A[i])
    const bNum = /^\d+$/.test(B[i])
    if (aNum && bNum) {
      const diff = Number(A[i]) - Number(B[i])
      if (diff !== 0) return diff
    } else if (aNum !== bNum) {
      return aNum ? -1 : 1
    } else if (A[i] !== B[i]) {
      return A[i] < B[i] ? -1 : 1
    }
  }
  return 0
}

function matchChannel(v, ch) {
  if (!VALID_CHANNELS.has(ch)) {
    throw new Error(`未知通道: ${ch}（可选: stable, rc, beta, alpha, all）`)
  }
  if (!isValidSemver(v)) return false
  const [, pre] = splitSemver(v)
  if (!pre) return true
  const tag = pre.split('.')[0].toLowerCase()
  switch (ch) {
    case 'stable':
      return false
    case 'rc':
      return tag === 'rc'
    case 'beta':
      return tag === 'rc' || tag === 'beta'
    case 'alpha':
    case 'all':
      return true
  }
}

function pickNewest(input, channel = 'rc') {
  const ch = String(channel).trim().toLowerCase()
  if (!VALID_CHANNELS.has(ch)) {
    throw new Error(`未知通道: ${ch}（可选: stable, rc, beta, alpha, all）`)
  }
  const list = typeof input === 'string' ? [input] : input
  if (!Array.isArray(list) || list.length === 0) return null
  const candidates = list.filter((v) => matchChannel(v, ch))
  if (candidates.length === 0) return null
  return candidates.reduce((max, v) => (cmp(v, max) > 0 ? v : max))
}

function main(argv = process.argv.slice(2)) {
  if (argv[0] === '--compare') {
    const [, a, b] = argv
    if (!isValidSemver(a) || !isValidSemver(b)) {
      process.exit(2)
    }
    process.exit(cmp(a, b) > 0 ? 0 : 1)
  }

  let parsed
  try {
    parsed = JSON.parse(fs.readFileSync(0, 'utf8'))
  } catch {
    process.exit(1)
  }

  const channel = argv[0] || process.env.DSH_CHANNEL || 'rc'
  let newest
  try {
    newest = pickNewest(parsed, channel)
  } catch (err) {
    process.stderr.write(`[dsh] ${err.message}\n`)
    process.exit(1)
  }
  if (!newest) process.exit(1)
  process.stdout.write(`${newest}\n`)
}

module.exports = { cmp, isValidSemver, matchChannel, pickNewest }

if (require.main === module) {
  main()
}
