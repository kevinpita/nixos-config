const { readFile } = require('node:fs/promises')
const { join } = require('node:path')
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

module.exports = async function applyNixSettings(store) {
  const path = join(app.getPath('userData'), 'nix-settings.json')
  try {
    const text = await readFile(path, 'utf8').catch((error) => {
      if (error.code !== 'ENOENT') throw error
      return null
    })
    if (text === null) return

    const managed = JSON.parse(text)
    if (!isObject(managed) || !isObject(managed.settings ?? {}) || !isObject(managed.ui ?? {})) {
      throw new Error('Expected an object with settings and ui objects')
    }
    const settings = changes(store.getSettings(), managed.settings ?? {})
    if (Object.keys(settings).length) await store.updateSettingsAndFlush(settings)
    const ui = changes(store.getUI(), managed.ui ?? {})
    if (Object.keys(ui).length) store.updateUI(ui)
  } catch (error) {
    console.error(`[nix-settings] Could not apply ${path}:`, error)
  }
}
