import { spawn, spawnSync } from 'node:child_process'
import { cpSync, existsSync, readdirSync, rmSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import process from 'node:process'

const UNINSTALLER_NAME = 'Uninstall Lumiere.exe'
const EXECUTABLE_NAME = 'Lumiere.exe'
const UNINSTALL_REGISTRY_KEY = 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall'
const COPY_DEADLINE_MS = 15_000

const repositoryRoot = resolve(import.meta.dirname, '..')
const desktopRoot = join(repositoryRoot, 'apps', 'desktop')
const builtAppDir = join(repositoryRoot, 'artifacts', 'release', 'win-unpacked')

if (process.platform !== 'win32') {
  console.error('pnpm install:win is only supported on Windows.')
  process.exit(1)
}

function run(command, args, cwd = repositoryRoot) {
  const result = spawnSync(command, args, { cwd, stdio: 'inherit' })
  if (result.status !== 0) {
    process.exit(result.status ?? 1)
  }
}

function findInstallDir() {
  const result = spawnSync(
    'reg',
    ['query', UNINSTALL_REGISTRY_KEY, '/s', '/v', 'UninstallString'],
    {
      encoding: 'utf8',
    },
  )
  if (result.status !== 0) return null
  for (const line of result.stdout.split(/\r?\n/)) {
    const match = line.match(/"([^"]*Uninstall Lumiere\.exe)"/)
    if (match) return dirname(match[1])
  }
  return null
}

function replaceInstallDir(installDir) {
  const deadline = Date.now() + COPY_DEADLINE_MS
  for (;;) {
    try {
      for (const entry of readdirSync(installDir)) {
        if (entry === UNINSTALLER_NAME) continue
        rmSync(join(installDir, entry), { recursive: true, force: true })
      }
      for (const entry of readdirSync(builtAppDir)) {
        cpSync(join(builtAppDir, entry), join(installDir, entry), { recursive: true, force: true })
      }
      return
    } catch (error) {
      if (Date.now() >= deadline) throw error
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 500)
    }
  }
}

console.log('1/4 Building Windows Rust Host in release mode...')
run('cargo', ['build', '--locked', '--release', '-p', 'lumiere-windows-host'])

console.log('2/4 Building Electron bundle and unpacked Windows app...')
run('pnpm', ['exec', 'electron-vite', 'build'], desktopRoot)
run('pnpm', ['exec', 'electron-builder', '--win', 'dir', '--x64'], desktopRoot)

if (!existsSync(join(builtAppDir, EXECUTABLE_NAME))) {
  console.error(`Expected packaged app at ${join(builtAppDir, EXECUTABLE_NAME)}`)
  process.exit(1)
}

const installDir = findInstallDir()
if (!installDir) {
  console.error(
    'Lumiere is not installed for the current user. Run Lumiere-Setup-<version>-x64.exe once first.',
  )
  process.exit(1)
}

console.log(`3/4 Quitting Lumiere and replacing ${installDir}...`)
spawnSync('taskkill', ['/IM', EXECUTABLE_NAME, '/F'], { stdio: 'ignore' })
replaceInstallDir(installDir)

console.log('4/4 Launching Lumiere...')
const child = spawn(join(installDir, EXECUTABLE_NAME), [], { detached: true, stdio: 'ignore' })
child.unref()

console.log('Done! Lumiere has been updated and launched.')
