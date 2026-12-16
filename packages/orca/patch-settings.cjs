const { createHash } = require('node:crypto')
const { closeSync, openSync, readFileSync, renameSync, writeFileSync } = require('node:fs')
const { createRequire } = require('node:module')

const [archive, asarModule] = process.argv.slice(2)
const { extractFile, getRawHeader } = require(asarModule)
const pickle = createRequire(require.resolve(asarModule))('chromium-pickle-js')
const { header, headerSize } = getRawHeader(archive)
const chunks = header.files.out.files.main.files.chunks.files
const boot = Object.keys(chunks).filter(name => /^main-lazy-boot-[\w-]+\.js$/.test(name))
if (boot.length !== 1 || chunks[boot[0]].unpacked) {
  throw new Error('Expected one packed Orca desktop boot chunk')
}
const entry = chunks[boot[0]]
const source = extractFile(archive, `out/main/chunks/${boot[0]}`).toString('utf8')
const anchor = /(\.profileStateStartup=\{[^{}]*\};(?:let|const) ([\w$]+)=[\w$]+\.store;)([\w$.]+)\.store=\2;/g
if ([...source.matchAll(anchor)].length !== 1) {
  throw new Error('Orca desktop profile startup changed; update the settings hook')
}
const replacement = Buffer.from(source.replace(anchor, (_, loadStore, store, state) =>
  `${loadStore}if(!${state}.isServeMode)await require(require("node:path").join(process.resourcesPath,"nix-settings.cjs"))(${store});${state}.store=${store};`
))

const start = Number(entry.offset)
const end = start + entry.size
const growth = replacement.length - entry.size
entry.size = replacement.length
const { algorithm, blockSize } = entry.integrity
const hash = (bytes) => createHash(algorithm).update(bytes).digest('hex')
entry.integrity.hash = hash(replacement)
entry.integrity.blocks = []
for (let offset = 0; offset <= replacement.length; offset += blockSize) {
  entry.integrity.blocks.push(hash(replacement.subarray(offset, offset + blockSize)))
}

// Keep the unpacked entries as shipped, including entries without files on disk.
function shiftPackedOffsets(files) {
  for (const file of Object.values(files)) {
    if (file.files) shiftPackedOffsets(file.files)
    else if (Number(file.offset) >= end) file.offset = String(Number(file.offset) + growth)
  }
}
shiftPackedOffsets(header.files)

const packed = readFileSync(archive).subarray(8 + headerSize)
const newHeader = pickle.createEmpty()
newHeader.writeString(JSON.stringify(header))
const headerBytes = newHeader.toBuffer()
const size = pickle.createEmpty()
size.writeUInt32(headerBytes.length)
const output = `${archive}.tmp`
const fd = openSync(output, 'wx')
try {
  for (const part of [size.toBuffer(), headerBytes, packed.subarray(0, start), replacement, packed.subarray(end)]) {
    writeFileSync(fd, part)
  }
} finally {
  closeSync(fd)
}
renameSync(output, archive)
