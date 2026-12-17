# Value syntax

`get` prints a value in exactly the form `set` accepts, so copy-edit-paste works.

| Type | Text | Example |
|---|---|---|
| string | as-is (no quotes on the command line) | `set property X.Name Some name` |
| number / int | `1.5`, `-3` | |
| bool | `true` / `false` | |
| Vector3 | `x,y,z` | `0,5,-10` |
| Vector2 | `x,y` | |
| CFrame | `x,y,z` (no rotation), `x,y,z,rx,ry,rz` (degrees, like Orientation), or 12 components | `0,10,0,0,90,0` |
| Color3 | `#rrggbb` or `r,g,b` (0-255) | `#ff8000` |
| BrickColor | name or number | `Bright red` |
| Enum | item name or number, case-insensitive (`Enum.Material.Neon` also ok) | `Neon` |
| Instance ref | path or `nil` | `game.Workspace.Spawn` |
| UDim2 | `xs,xo,ys,yo` | `0.5,0,1,-10` |
| UDim | `scale,offset` | `0.5,0` |
| Rect | `x0,y0,x1,y1` | |
| NumberSequence | `time:value[:envelope]` pairs, or one number | `0:1 1:0` |
| ColorSequence | `time:#hex` pairs, or one color | `0:#ff0000 1:#0000ff` |
| NumberRange | `min[,max]` | `2,5` |
| PhysicalProperties | `density,friction,elasticity[,frictionW,elasticityW]` or `nil` | |
| Font | `Family[,Weight[,Style]]` or an asset URL as family | `SourceSansPro,Bold,Normal` |
| Faces / Axes | comma list | `Top,Front` / `X,Y` |

Attributes: an existing attribute keeps its type. A new one is inferred:
`true`/`false` → bool, a number → number, `#rrggbb` → Color3, anything else →
string. Force it with `--type Vector3` (etc.). `nil` removes the attribute.

`set property <script>.Source -` prints `(N lines)`, not the source.

Notes

- In `allprops`, string values are quoted (`Name="Door"`) and attributes are
  prefixed `@`, tags line is `#Tags=`. Strip those when passing to `set`.
- `Position`/`Orientation`/`Rotation`/`BrickColor` are hidden in `allprops`
  for parts; `CFrame` (`x,y,z,rx,ry,rz`) and `Color` carry the same information.
  You can still `set property X.Position 0,5,0`.
- A negative first number is fine: `set property X.Velocity -1,0,0`.
- Exit 5 = the text didn't parse for that property's type; exit 6 = read-only.
