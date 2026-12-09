const { spawn } = require('node:child_process')
const { watch } = require('node:fs')
const { readFile, realpath } = require('node:fs/promises')
const { basename, dirname, join } = require('node:path')
const { isDeepStrictEqual } = require('node:util')
const { app } = require('electron')

const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value)

// Managed objects merge into the stored ones, so Orca keeps the state that it
// stores next to the configuration, such as discovered model lists.
const merge = (current, managed) => {
  if (!isObject(current) || !isObject(managed)) return managed
  const merged = { ...current }
  for (const [key, value] of Object.entries(managed)) merged[key] = merge(current[key], value)
  return merged
}

const changes = (current, managed) => Object.fromEntries(
  Object.entries(managed)
    .map(([key, value]) => [key, merge(current[key], value)])
    .filter(([key, value]) => !isDeepStrictEqual(current[key], value))
)

// Runs fn 300 ms after the last call. A call during a run starts one more run
// after it ends.
function debounced(fn) {
  let timer = null
  let running = false
  let pending = false
  const run = async () => {
    timer = null
    if (running) {
      pending = true
      return
    }
    running = true
    await fn()
    running = false
    if (pending) {
      pending = false
      run()
    }
  }
  return () => {
    clearTimeout(timer)
    timer = setTimeout(run, 300)
  }
}

// Applies the file to the store. Returns false when the file is not valid.
async function apply(store, path) {
  try {
    const managed = JSON.parse(await readFile(path, 'utf8'))
    if (!isObject(managed) || !isObject(managed.settings ?? {}) || !isObject(managed.ui ?? {})) {
      throw new Error('Expected an object with settings and ui objects')
    }
    const settings = changes(store.getSettings(), managed.settings ?? {})
    if (Object.keys(settings).length) await store.updateSettingsAndFlush(settings)
    const ui = changes(store.getUI(), managed.ui ?? {})
    if (Object.keys(ui).length) store.updateUI(ui)
    return true
  } catch (error) {
    console.error(`[nix-settings] Could not apply ${path}:`, error)
    return false
  }
}

// Sends the configuration to orca-settings, which drops state and writes the
// repository file only when the configuration changed.
function capture(store) {
  return new Promise((resolve) => {
    const child = spawn('orca-settings', ['sync'], { stdio: ['pipe', 'ignore', 'inherit'] })
    child.on('error', (error) => {
      console.error('[nix-settings] Could not run orca-settings:', error)
      resolve()
    })
    child.on('exit', (code) => {
      if (code) console.error(`[nix-settings] orca-settings sync exited with ${code}`)
      resolve()
    })
    child.stdin.on('error', () => {})
    child.stdin.end(JSON.stringify({ settings: store.getSettings(), ui: store.getUI() }))
  })
}

// nix-settings.json links to orca/settings.json in the repository checkout.
// Edits of the file apply at once, and changes in the app go back to the file.
// Without the file, or with an invalid file, nothing goes back to it.
module.exports = async function applyNixSettings(store) {
  const path = join(app.getPath('userData'), 'nix-settings.json')
  const target = await realpath(path).catch(() => null)
  if (target === null) return

  let valid = await apply(store, target)
  const fromFile = debounced(async () => {
    valid = await apply(store, target)
  })
  const toFile = debounced(async () => {
    if (valid) await capture(store)
  })
  // Watch the directory: git and editors replace the file with a new one.
  watch(dirname(target), (_, name) => {
    if (name === basename(target)) fromFile()
  }).on('error', (error) => console.error('[nix-settings] Could not watch the file:', error))
  store.onSettingsChanged(toFile)
  store.onUIChanged(toFile)
}
