const { readFile } = require('node:fs/promises')
const { join } = require('node:path')
const { isDeepStrictEqual } = require('node:util')
const { app } = require('electron')

module.exports = async function applyNixSettings(store) {
  const path = join(app.getPath('userData'), 'nix-settings.json')
  try {
    const text = await readFile(path, 'utf8').catch((error) => {
      if (error.code !== 'ENOENT') throw error
      return null
    })
    if (text === null) return

    const managed = JSON.parse(text)
    if (!managed || typeof managed !== 'object' || Array.isArray(managed)) {
      throw new Error('Expected a settings object')
    }
    const current = store.getSettings()
    const changes = Object.entries(managed).filter(([key, value]) => !isDeepStrictEqual(current[key], value))
    if (changes.length) await store.updateSettingsAndFlush(Object.fromEntries(changes))
  } catch (error) {
    console.error(`[nix-settings] Could not apply ${path}:`, error)
  }
}
