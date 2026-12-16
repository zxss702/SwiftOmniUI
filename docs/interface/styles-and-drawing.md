# Styles and drawing

SwiftOmniUI follows SwiftUI's styling model: environment-propagated modifiers
(`.font`, `.foregroundStyle`, `.tint`, `.buttonStyle`, `.textFieldStyle`,
`.pickerStyle`, `.listStyle`, `.toggleStyle`, `.labelStyle`), `ViewModifier`
composition, and color-scheme-aware colors and brushes. Everything resolves in
Swift before a host receives a control patch; the host sees concrete semantic
properties.

## ColorScheme values

`Color` stores exact sRGB channels and optionally a light and dark variant:

```swift
let surface = Color(light: .white, dark: Color("#18181B"))
let accent = Color("#5B5BD6")
let translucent = Color("#805B5BD6")
let sameTranslucent = Color(red: 91.0 / 255, green: 91.0 / 255, blue: 214.0 / 255, opacity: 128.0 / 255)
```

Hex input accepts `#RGB`, `#ARGB`, `#RRGGBB`, or `#AARRGGBB`, the alpha first
when it is written. `Color(red:green:blue:opacity:)` uses SwiftUI's 0-1
components; `Color(red: 1, green: 0, blue: 0)` is opaque RGB red. Typed `Int`
byte channels and the older `alpha:` spelling remain supported for compatibility.
Named UI colors such as `.red` and `.cyan` carry light/dark palette variants,
so `.cyan` differs from constant RGB cyan (`Color("#00FFFF")`).

`ImageSource` follows the same color scheme rule:

```swift
let icon = ImageSource(light: "edit.png", dark: "edit-dark.png")
Image(icon)
```

The differ resolves the color scheme variant for the element wearing it. A system
color scheme change invalidates those resolved uses. The host therefore receives one
concrete color or resource name and needs no parallel color scheme binding model.

Use `@Environment var app: AppInfo` only when application logic needs the
color scheme as a value. A themed color or image follows the color scheme without an
application branch.

## Flat colors and brushes

`background` takes one colour or a brush, and it is one property whichever
it carries. A brush can be solid, linear, or radial:

```swift
let wash = Brush.linearGradient(
    [
        GradientStop(.cornflowerBlue, 0),
        GradientStop(.indigo, 1),
    ],
    startPoint: Point(0, 0),
    endPoint: Point(1, 1))

VStack {
    Text("Gradient")
        .foregroundStyle(.white)
}
.background(wash)
```

Gradient points are fractions of the painted bounds. Offsets run from zero at
the start to one at the end. A radial gradient supplies a fractional center
and radius. ColorScheme-aware colors inside gradient stops resolve with the element
that uses the brush.

Brush interpolation is valid only when the standing and destination values
have the same semantic shape: the same brush kind and compatible stop
structure. Otherwise the host snaps to the destination.

## Shapes

Shape controls are retained native drawing surfaces with a shared shape
vocabulary:

- `Rectangle` and `Ellipse`;
- `Line`;
- `Path` with path data;
- `Polygon` and `Polyline` with `Point` values.

Common shape modifiers include fill, stroke, stroke width and dash
settings, aspect, and `renderTransform`. Geometry-specific modifiers such as a
rectangle's corner radius or line endpoints remain on the matching shape.

```swift internals
Rectangle()
    .cornerRadius(14)
    .fill(.linearGradient(
        [GradientStop(.cornflowerBlue, 0), GradientStop(.indigo, 1)],
        startPoint: Point(0, 0),
        endPoint: Point(1, 0)))
    .stroke(.solidColor(.white))
    .strokeWidth(2)
    .frame(height: 80)
```

The host maps this description to its native path and paint types. Path data
and fill rules are SwiftOmniUI values; platform path objects do not cross the
boundary.

## Canvas

`Canvas` is the escape hatch for retained, command-based 2D drawing. Its
drawing closure produces a deterministic list of `DrawCommand` values:

```swift
Canvas {
    Draw.fillColor(.cornflowerBlue)
    Draw.fillRoundedRectangle(
        x: 0,
        y: 0,
        width: 160,
        height: 48,
        cornerRadius: 8)

    Draw.foregroundStyle(.white)
    Draw.fontSize(15)
    Draw.drawText(
        "Ready",
        x: 0,
        y: 0,
        width: 160,
        height: 48,
        horizontalAlignment: .center,
        verticalAlignment: .center)
}
.frame(height: 48)
```

Commands execute in order. Color, stroke, font, alpha, and transform commands
change the state used by later drawing commands. `saveState` and
`restoreState` bound temporary transform or paint changes.

The interaction handlers report points in the canvas's own coordinate space:
`onPressed`, `onDragged`, and `onReleased`. A state
change that alters the command list rebuilds the drawing description; a host
may animate compatible command values without rebuilding the application tree.

`Canvas` is for drawing content, not for recreating standard controls.
Use accepted controls whenever native input, focus, selection, or accessibility
semantics already exist.

Verified shape, brush, visual-state, and drawing coverage is recorded in
[Platform contract](../platform-contract.md).
