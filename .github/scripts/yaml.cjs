// A reader for owners.yaml only: two-level mappings, inline [a, b] lists,
// block lists ("- a" lines under an empty key) and scalars, which is all that
// file uses (lib/community/owners.rb refuses anything else). github-script has no YAML library and
// this repo keeps no node_modules.
function parse (text) {
  const root = {}
  const stack = [{ indent: -1, node: root }]
  let open = null // the last key with no value on its line: its parent and name
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.replace(/\s+#.*$/, '').replace(/\s+$/, '')
    if (!line.trim() || line.trim().startsWith('#')) continue
    const indent = line.search(/\S/)
    const item = line.trim().match(/^-\s+(.*)$/)
    if (item) {
      // a block list item belongs to the empty key just above it
      if (open && indent >= open.indent) {
        const cur = open.parent[open.key]
        if (!Array.isArray(cur)) {
          if (cur && typeof cur === 'object' && Object.keys(cur).length) continue
          open.parent[open.key] = []
        }
        open.parent[open.key].push(item[1].replace(/^['"]|['"]$/g, ''))
      }
      continue
    }
    const m = line.trim().match(/^("?)([^":]+)\1:\s*(.*)$/)
    if (!m) continue
    const key = m[2].trim()
    const rest = m[3]
    while (stack.length > 1 && stack[stack.length - 1].indent >= indent) stack.pop()
    const parent = stack[stack.length - 1].node
    open = null
    if (rest === '') {
      parent[key] = {}
      stack.push({ indent, node: parent[key] })
      open = { parent, key, indent }
    } else if (rest.startsWith('[') && !rest.endsWith(']')) {
      // A list over several lines isn't read; kept as text, which counts as
      // owned (fail closed). validate refuses this layout anyway.
      parent[key] = rest
    } else if (rest.startsWith('[')) {
      parent[key] = rest.replace(/^\[|\]$/g, '').split(',').map(s => s.trim().replace(/^['"]|['"]$/g, '')).filter(Boolean)
    } else {
      parent[key] = rest.replace(/^['"]|['"]$/g, '')
    }
  }
  return root
}
module.exports = { parse }
