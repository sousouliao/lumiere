import { execFileSync, spawnSync } from 'node:child_process'
import { cpSync, existsSync, rmSync } from 'node:fs'
import { join, resolve } from 'node:path'
import process from 'node:process'

const DEFAULT_SIGN_IDENTITY = 'Lumiere Local Signing'
const repositoryRoot = resolve(import.meta.dirname, '..')
const desktopRoot = join(repositoryRoot, 'apps', 'desktop')
const builtApp = join(repositoryRoot, 'artifacts', 'release', 'mac-arm64', 'Lumiere.app')
const targetApp = '/Applications/Lumiere.app'

if (process.platform !== 'darwin') {
  console.error('pnpm install:mac is only supported on macOS.')
  process.exit(1)
}

function run(command, args, cwd = repositoryRoot) {
  const result = spawnSync(command, args, { cwd, stdio: 'inherit' })
  if (result.status !== 0) {
    process.exit(result.status ?? 1)
  }
}

function findSigningIdentity() {
  const requested = process.env.LUMIERE_MAC_SIGN_IDENTITY || DEFAULT_SIGN_IDENTITY
  try {
    const output = execFileSync('security', ['find-identity', '-v', '-p', 'codesigning'], {
      encoding: 'utf8',
    })
    return output.includes(`"${requested}"`) ? requested : null
  } catch {
    return null
  }
}

console.log('1/4 Building Swift LumiereMacHost and macOS Liquid Glass addon...')
run('swift', ['build', '-c', 'release', '--package-path', 'hosts/macos'])
run('node', ['apps/desktop/scripts/build-macos-glass.mjs'])

console.log('2/4 Building Electron bundle and macOS app...')
run('pnpm', ['exec', 'electron-vite', 'build'], desktopRoot)
run('pnpm', ['exec', 'electron-builder', '--mac', 'dir', '--arm64'], desktopRoot)

if (!existsSync(builtApp)) {
  console.error(`Expected packaged app at ${builtApp}`)
  process.exit(1)
}

const identity = findSigningIdentity()
if (identity) {
  console.log(`3/4 Signing Lumiere.app with local certificate "${identity}"...`)
  const hostBinary = join(builtApp, 'Contents', 'Resources', 'bin', 'LumiereMacHost')
  if (existsSync(hostBinary)) {
    run('codesign', ['--force', '--sign', identity, hostBinary])
  }
  run('codesign', ['--force', '--deep', '--sign', identity, builtApp])
} else {
  console.log(
    `3/4 Skipping code signing (no "${DEFAULT_SIGN_IDENTITY}" certificate found in Keychain).`,
  )
}

console.log('4/4 Replacing /Applications/Lumiere.app and launching...')
spawnSync('osascript', ['-e', 'tell application "Lumiere" to quit'], { stdio: 'ignore' })
spawnSync('sleep', ['1'])
rmSync(targetApp, { recursive: true, force: true })
cpSync(builtApp, targetApp, { recursive: true, verbatimSymlinks: true })
run('open', ['-a', targetApp])

console.log('Done! Lumiere has been updated and launched.')
