# The atlas

Open `index.html` in a browser. No build, no server.

## Add a system

Add a plate to a file in `plates/` (a new file also needs its `<script>` line in `index.html`):

```js
plate('Combat', 'melee', 'Melee', { src: 'world/combat/package.d', doc: 'ARCHITECTURE.md', see: 'damage' })
.flow('One swing', `
t 0,0 Swing timer
r 1,0 One roll|1 to 10000 :hot >damage
t > r : runs out
`);
```

| line | means |
|---|---|
| `id column,row Title\|second line` | a box; `:db` `:file` `:state` `:ask` `:client` `:hot` `:stop` change its shape, `>id` opens another plate |
| `a > b : label` | an arrow, and one step when played, in the order written; `~>` is dashed |
| `.seq` first line `a=Client \| s=Server` | the columns; then `a > s : message`, or `s . does this` |
| `.roll` one `Title\|second line` each | things tried in order |

`src` is under `source/dmangos/`, `doc` under `docs/`, `see` names other plates. Keep every label to a few words.

`tools/harness/atlas-check.py` fails on a plate that names a file, plate or box that does not exist;
`--uncovered` lists the source files no plate names yet. `index.html#all` shows every plate.
