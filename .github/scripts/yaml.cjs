// A reader for owners.yaml only: two-level mappings, inline [a, b] lists and
// scalars, which is all that file uses. github-script has no YAML library and
// this repo keeps no node_modules.
function parse (text) {
  const root = {}
  const stack = [{ indent: -1, node: root }]
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.replace(/\s+#.*$/, '').replace(/\s+$/, '')
    if (!line.trim() || line.trim().startsWith('#')) continue
    const indent = line.search(/\S/)
    const m = line.trim().match(/^("?)([^":]+)\1:\s*(.*)$/)
    if (!m) continue
    const key = m[2].trim()
    const rest = m[3]
    while (stack.length > 1 && stack[stack.length - 1].indent >= indent) stack.pop()
    const parent = stack[stack.length - 1].node
    if (rest === '') {
      parent[key] = {}
      stack.push({ indent, node: parent[key] })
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
