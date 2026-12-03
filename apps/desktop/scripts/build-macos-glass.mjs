import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, statSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import process from 'node:process'
import { fileURLToPath } from 'node:url'

if (process.platform !== 'darwin') {
  process.exit(0)
}

const scriptDir = dirname(fileURLToPath(import.meta.url))
const desktopDir = resolve(scriptDir, '..')
const sourcePath = join(desktopDir, 'native/macos/liquid_glass.mm')
const buildDir = join(desktopDir, 'native/macos/build')
const outputPath = join(buildDir, 'lumiere_liquid_glass.node')

function findNodeIncludeDir() {
  const candidates = [
    join(dirname(dirname(process.execPath)), 'include/node'),
    '/opt/homebrew/include/node',
    '/usr/local/include/node',
  ]
  for (const dir of candidates) {
    if (existsSync(join(dir, 'node_api.h'))) {
      return dir
    }
  }
  throw new Error(
    `Could not locate node_api.h in ${candidates.join(', ')}. Install Node headers to build macOS Liquid Glass.`,
  )
}

function isUpToDate() {
  if (!existsSync(outputPath)) return false
  return statSync(outputPath).mtimeMs >= statSync(sourcePath).mtimeMs
}

if (isUpToDate()) {
  process.exit(0)
}

mkdirSync(buildDir, { recursive: true })
const nodeIncludeDir = findNodeIncludeDir()

execFileSync(
  'clang++',
  [
    '-std=c++17',
    '-ObjC++',
    '-fobjc-arc',
    '-O2',
    '-bundle',
    '-undefined',
    'dynamic_lookup',
    `-I${nodeIncludeDir}`,
    '-framework',
    'AppKit',
    '-framework',
    'Foundation',
    '-o',
    outputPath,
    sourcePath,
  ],
  { stdio: 'inherit' },
)
