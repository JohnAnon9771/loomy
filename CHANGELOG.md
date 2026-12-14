# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - unreleased

Restructure of the rendering pipeline. The public API — `Loomy.render`,
`Loomy.generate`, `Loomy.to_blob`, `Loomy.define_style`, `Loomy.register_effect`
— is unchanged. Every golden reference image renders pixel-identically except
`mockup_result.png`, which moves with the `contrast:` fix under Changed.

### Added

- `layer` takes a `Vips::Source` or a `Vips::Image` as well as a path, so a
  composition can start from an image that is still downloading. libvips
  parses the header as soon as its bytes arrive, so layout runs at once and
  the decode keeps pace with the download instead of following it. A source
  is opened once by the cache, at the access mode the render needs; an image
  is used as the caller opened it. Neither can be read again, so neither is
  shrunk on load, and when a write fails the stream's own handle is read a
  second time to tell a broken source from a refused write. A decode failure
  is still `InvalidSource`: `#source` is what the layer was given, and `#path`
  is that only when it was a path.
- `background:` as a canvas option: an opaque colour the finished image is
  flattened onto, so it comes out with three bands instead of four. Every
  render composites onto a transparent canvas, so before this a JPEG written
  back out as PNG or WebP always gained an alpha channel it never had. A
  translucent colour is refused, since flattening onto it would leave alpha
  behind; a render under `premultiplied:` is unpremultiplied before it is
  flattened.
- `crop:` on file layers: a region of the upright source, as `[x, y, width,
  height]` or a `Loomy::Bounds`, cut out before the layer is measured, so
  `width:`, `height:` and `fit:` apply to the region. It is what reproduces a
  centre crop at the source's own scale, which no `fit:` can express: `:cover`
  scales the whole image first. A region running off the source raises
  `LayoutError` rather than coming back smaller than declared; a crop on a
  source with no pixels of its own, or alongside `trim:`, is refused where it
  is declared. Unlike trim it needs no scan, so the source can still stream.
- `Loomy.measure` and a `name:` property on layers, groups and stacks. It lays a
  declaration out without rendering and returns each named node's frame in
  canvas coordinates, after fit, trim, alignment and stacking. Before this, the
  only way to pin something to a contain-fit image's real box was to copy the
  engine's `contain` arithmetic, which is what `examples/ecommerce_banner.rb`
  did and no longer does (#42). `fetch` on an unmeasured name raises
  `UnknownNode`; a name used twice raises `DuplicateName`.
- `opacity:` on layers, groups and stacks — a share of full opacity from `0.0`
  to `1.0`, applied to the node's alpha where it meets its parent. On a group it
  fades the composited result, which is a different picture from fading each
  child: where two children overlap, one composed thing at half opacity reads
  127 and two half-opacity things stacked read 64, and only the first is what
  fading a group should mean. It is refused rather than clamped outside its
  range, because `opacity: 50` — a percentage, written the way percentages are
  written — clamps to a fully opaque layer and so looks like it worked. Effects
  run before it, and `opacity: 0` keeps its slot in the layout rather than being
  pruned: dropping it would move everything after it in a stack, and under
  `blend: :source` an alpha of 0 still clears what is beneath it.
- `premultiplied:` as a canvas option, forwarded to libvips' `composite`. Needed
  to reproduce a pipeline that composites with premultiplied alpha, where the
  flag is true whenever the base image is under a multiply filter — without it
  that composition is not reproducible. It applies to nested group and stack
  composites as well as the canvas': under the flag a group's composited result
  genuinely is premultiplied, so the parent claiming so of its child is the only
  consistent reading, and a canvas-only flag would be measurably inert for any
  tree that nests. It is a no-op wherever alpha is 255, so no reference image
  moves. `compositing_space:` is deliberately *not* exposed alongside it: its
  only useful value returns a float scRGB image in 0..1, which would change the
  type `generate` hands back and break the mid-grey pivot every effect is
  written around.
- `Layout::Engine`, a measure/arrange pass that resolves every node's size and
  position before any pixel work. Geometry used to be split across
  `Planner::Builder`, `Ops::Layer` and `Ops::Stack`.
- Main-axis distribution on stacks: `distribute:` accepts `:start`, `:center`,
  `:end` and `:space_between`. The old AST described `valign` as main-axis
  distribution in a comment, but nothing ever implemented it.
- `Loomy::Error` hierarchy that is actually raised, in two levels.
  `DeclarationError` covers a declaration that cannot be honoured —
  `SourceNotFound`, `InvalidSource`, `InvalidColor`, `UnknownStyle`,
  `UnknownProperty`, `InvalidValue`, `UnknownEffect`, `LayoutError` — and
  `ProcessingError` covers a declaration that could not be carried out:
  `BackendError`, `EncodeError`, `InternalError`. Two levels rather than a flat
  list because a caller routing errors — to an HTTP status, a retry, a bug
  report — rescues the category, so a leaf added later needs no change
  downstream. Each error also answers `#code` with a stable symbol, which is
  what belongs on a wire: class names get renamed and a downstream error code
  should not move when they do. No `status_code`: whether a missing source is a
  404, a 400 or a 422 depends on where the path came from, and only the caller
  knows.
- Every `Vips::Error` is wrapped instead of escaping raw, with `#cause`
  preserved and libvips' own message quoted under ours. `Loomy::Error` was
  documented as the single catch-all a caller needs, and it was not: a broken
  source, a bad blend mode, an unknown output format and a failed encode all
  came out as `Vips::Error`, which does not descend from it. Telling "the image
  you sent is broken" from "libvips failed" meant matching on a message string
  that moves with every libvips upgrade.
- Sources are opened with `fail_on: :truncated`, so a file whose pixel data
  stops half-way raises `InvalidSource` naming it. A truncated PNG used to open,
  measure, composite and write with no exception at all — libvips filled the
  missing half and the output was quietly wrong — while the same truncation in a
  JPEG was refused, so whether a partial upload was an error depended on the
  format. Pixel-neutral on every reference image.
- The write distinguishes a source that will not decode from an encode that
  failed, which arrive as the same exception: libvips is demand-driven, so the
  write is the first time any pixel is read. On failure the sources are re-read
  to attribute it, which costs a decode per source and only ever after a failure
  has already happened.
- `blend:` is checked at declaration time by asking libvips — a one-pixel
  composite, once per mode per process — and raises `InvalidValue` listing every
  mode it would have taken. It was previously left unchecked on the grounds that
  copying libvips' list here would drift from the installed version, which is
  still true and is why the list is asked for rather than copied. Unchecked, and
  with the render now wrapping what libvips raises, a caller's typo would have
  been reported as `ProcessingError` — our fault — when it is the declaration
  that is wrong.
- An effect with no registered processor raises `UnknownEffect` instead of being
  skipped. Skipping handed back an image the declaration did not ask for with
  nothing saying so — the same class of silently-wrong output as an unparseable
  colour rendering black. Lookup is by exact class, so this also catches a
  subclass of a registered effect, which used to be dropped without a word.
- Values are checked against their vocabulary, not just property names.
  `align: :top`, `valign: :left`, `fit: :squish`, `trim: :yes`,
  `distribute: :around`, `stack(:sideways)`, a misspelled `anchor:` half and an
  unknown gradient `direction:` were all accepted and quietly ignored; each now
  raises `InvalidValue` naming what was expected.
- `width:` and `height:` are checked too, against a union rather than a list: an
  Integer of pixels, a percentage String, or `:fill`. `width: :fil` and
  `width: '50'` used to reach layout as *no size at all*, so the node took the
  parent box and the mistake looked like it had worked.
- `Render::Trimmer`, and with it a choice of what `trim:` measures: `:alpha` for
  the extent of the pixels that are not fully transparent, `:color` for the old
  `find_trim` scan against a background colour, `:auto` to pick by whether the
  source has an alpha channel. `:auto` is the default and what `trim: true`
  means, so writing it out says the same as leaving it off, the way `fit:
  :contain` does. `bounds_of` takes the same modes, so what it
  reports and what `trim:` crops to cannot come apart. Both modes have a
  legitimate use — `:color` is the only one that can trim opaque artwork with a
  uniform border — and the bug was having no way to say which one you meant.
  The alpha scan is also the cheaper of the two: ~17ms against ~113ms on a
  4200x4800 source, paid once per source in the measure pass.
- `AST::Effect#no_op?`, so custom effects take part in pruning. Pruning used to
  dispatch through one hardcoded visitor method per built-in effect.
- `rake test:baseline` for regenerating golden references deliberately. A
  golden whose pixels have not moved is left on disk rather than re-encoded, so
  the diff to review names only the references that really changed.
- RubyCritic code-smell analysis (`rake critic`, `rake critic:console`), wired
  into CI behind a score floor. `.reek.yml` disables the detectors that only
  fire on this codebase's shape and documents why; the rest stay on.
- `Render::Target`, the size and fit a source has to be loaded at, replacing a
  `(width, height, fit)` trio threaded through five SourceLoader methods.
- `relight` takes `type: :soft` or `type: :hard`, checked against that
  vocabulary. This is the opposite case to `blend:`: Loomy owns these names and
  maps them onto a blend mode, so libvips never sees the one you wrote and
  cannot list the valid ones. Unchecked, an unknown type surfaced as a bare
  `KeyError` from inside the processor, half-way through a render.
- `adjust_color` and `relight` name the keyword arguments they accept, as `blur`
  already did, so `relight map: "m.png", strenght: 2` raises instead of being
  dropped into the property hash and ignored.

### Changed

- An opaque file layer that covers the whole canvas (or group) at its origin,
  with `over`, no opacity and no effects, is composed onto directly instead
  of first being composited over a transparent background. The pixels are
  identical; the whole-canvas pass is saved. Re-encoding an 800x820 JPEG as
  WebP goes from 37.5 to 27.9 ms. Opacity is read from the source's header,
  so a source with an alpha band never qualifies, even when fully opaque.
- AST nodes are immutable. Rendering used to write layout results into the
  property hash it shared by reference with the AST, so rendering a tree twice
  gave different output.
- Each node kind has its own DSL builder. One builder served layers, groups and
  stacks, which is why `solid` was accepted on a group (and ignored) and a
  nested `layer` was accepted inside a leaf layer (and silently dropped).
- Sources are loaded straight at their final size, and the loader picks its
  strategy by format. `Vips::Image.thumbnail(path, …)` only helps for loaders
  with real shrink-on-load; for PNG and TIFF it decodes in full and then costs
  about twice as much as decoding and resizing directly. The two paths are
  pixel-identical.
- Trimming crops at full resolution and scales afterwards, instead of loading at
  twice the target width when that width happened to be below 1000.
- `Color` raises `InvalidColor` instead of returning opaque black, so a typo in
  a hex string no longer renders as a plausible-looking result.
- `required_ruby_version` is now `>= 3.2.0`. `Data.define` has been in use since
  before this release, so `>= 3.0.0` could never have worked.
- Effect processors registered with `Loomy.register_effect` take a third
  argument, the render's source loader, so an effect that reads a map from disk
  goes through the same cache and orientation handling as everything else.
- `render` and `to_blob` stream the sources they can prove are read once, top to
  bottom, instead of decoding them whole. Two layers over a 4200x4800 source
  grow RSS by +69 MB instead of +142 MB. A source is only streamed when the
  tree says it is read exactly once and carries neither `trim:` nor a
  displacement; anything else keeps random access, because a streamed source
  read a second time fails outright. `generate` hands the image back for the
  caller to read as often as it likes, so it streams nothing.
- A source layout draws smaller than its own pixels is decoded whole even by
  `render` and `to_blob`. Layout reports which ones it scaled down, and the
  pipeline takes streaming back before a pixel is read: `thumbnail_image`
  premultiplies in float at full resolution, and over a streamed source libvips
  runs it markedly slower. A noisy 4200x4800 PNG art reduced to 800 px and
  written as JPEG goes from 283 ms to 236 ms, and five such renders grow RSS by
  +265 MB instead of +135 MB until Ruby collects the decoded copies (+188 MB if
  it does after each). `VIPS_DISC_THRESHOLD` below the decoded size gets the
  memory back at the same speed; the README's *Peak memory* has the trade-off.
  `bench.rb` gains that art, rendered with libvips' operation cache off, since
  flat-colour sources decode in a few ms and hid the cost.
- `contrast:` pivots around mid-grey instead of being a second brightness. The
  two factors were folded into one gain — `linear([contrast * brightness], [0])`
  — so `contrast: 2.0` rendered exactly like `brightness: 2.0`, and
  `contrast: 0.5, brightness: 2.0` rendered exactly like no effect at all.
  `ColorAdjustment#no_op?` was conservative under the old maths and is exact
  under the new one. `mockup_result.png` moves with this.
- `relight`'s `strength:` scales the map towards mid-grey instead of being read
  by nothing but the pruner. Both blends leave a pixel alone where the map is
  mid-grey, so a flatter map is a weaker light; `strength: 1` renders
  byte-identically to before and `lighting.png` is unchanged.
- `Lighting#no_op?` is `strength.zero?`, matching `Displacement#no_op?`. It was
  `strength <= 0`, which now would prune a working effect: with the map scaled,
  a negative strength inverts the light rather than switching it off.
- `fit: :fill` is now `fit: :stretch`. `:fill` named two unrelated things in the
  same DSL — stretch to the declared box (`fit:`) and take the parent's box
  (`width:`/`height:`) — and the renderer collapsed both into `:stretch` on the
  way to the loader, so the unambiguous name already existed one layer down. The
  three fits are spelled the same in the DSL and in `Render::Target` now. There
  is no alias: `fit: :fill` raises `InvalidValue` listing the three.

### Fixed

- A `:contain` layer could be drawn at a slightly different scale than layout
  measured. Layout contains the source into its declared box and rounds the
  result; the loader then contained the source again into that rounded frame,
  which can make the other axis bind: 4200x4800 into `width: 1091, height:
  1246` is scale 0.25958 and a 1090x1246 frame, but into 1090x1246 it is
  0.25952. The frame was right and the art inside it 0.02% small, enough to
  shift fine detail by a fraction of a pixel. The loader now resamples from
  the declared box.
- A text layer with a `width:` had a frame bigger than the pixels it drew (#34).
  Layout wrapped the text at that width and then contained the wrapped size
  into it, as if the glyphs had been scaled to fill it; the renderer never
  scaled them. `align:`, stacks and an auto-sized canvas all worked from that
  frame, so the text landed off-position in silence — `'Sale'` at `width: 600`
  measured 600x226 around 61x23 of ink and sat 269px left of centre. `width:` on
  text is now where lines break and nothing more, and the frame is the size
  pango sets. The renderer also derived the wrap width on its own and only
  wrapped for an Integer, so `width: '50%'` wrapped in layout and drew as one
  long line, and `width: :fill` did not wrap at all; it now draws the very
  source layout measured. `height:` and `fit: :cover`/`:stretch` on text raise
  `InvalidValue` as the layer is declared, since they describe a box the text
  was never going to be scaled into.
- `trim:` could not see a white subject, and said nothing about it. It was
  libvips' `find_trim`, which measures distance from a background colour that
  defaults to **white**: a white subject on a transparent background is that
  background once flattened against it, so the whole image read as border and
  the scan came back empty. The empty result then fell through the
  `width.positive? && height.positive?` guards in `SourceLoader#load_trimmed`
  and `Layout::Engine#file_intrinsic` to the untrimmed image — a layer that
  asked to be trimmed, was not, and rendered as if it had been. Greyscale and
  CMYK sources missed for the same reason, which is the colourspace dependence
  the issue was opened about. `trim: true` now reads the alpha channel when the
  source has one, where colour cannot get the answer wrong, and falls back to
  the colour scan for artwork with no alpha to read. See Added for the modes.
- `to_blob` silently dropped `dpi`. Both it and `render` now share
  `Loomy::CANVAS_OPTIONS`.
- `Loomy::DSL::CanvasBuilder` and `Loomy::Bounds` were defined in
  `dsl/pipeline_builder.rb`, where Zeitwerk could not autoload them.
- Layout and rendering disagreed about EXIF-rotated sources. Measuring reads the
  header, which does not apply the orientation tag; libvips' `thumbnail` does
  apply it. A camera JPEG asked for 50x25 measured 50x25 and rendered 13x25.
  Orientation is now applied once, up front, and skipped for upright sources so
  it costs nothing in the common case.
- `bounds_of` opened the image itself instead of going through the loader, so it
  reported the frame the file is stored in while the render used the upright
  one: a 200x100 JPEG carrying orientation 6 answered 200x100 at (0,0) against a
  rendered 100x200. It also spelled its own trim threshold next to
  `SourceLoader::TRIM_THRESHOLD` and re-ran `find_trim` outside the per-render
  cache. It now measures through the loader, and accepts a `Pathname`.
- Displacement and lighting maps were read with a bare `Vips::Image` open, so a
  map used by two effects was decoded twice and an orientation tag on one was
  ignored.
- `fit: :contain`, the explicit spelling of the default, did not behave like the
  default: it took the "be exactly this box" path, so a layer's frame could
  claim 200x200 while the image was 175x200 and anything aligned against it
  landed off-centre.
- `bench.rb` passed `blur:`/`grayscale:` as keyword arguments, so its
  "with effects" scenario applied no effects. The performance figures in the
  README have been remeasured.
- `bench.rb` and the test suite generated different images under the same
  filenames in `test/assets`, and `TrimTest#setup` rewrote a committed fixture
  on every run. Fixtures are committed; `test/fixtures_test.rb` pins them.
- `assert_image_similar` created a golden reference when one was missing, so a
  new visual test could never fail on its first run.
- Effects treated alpha as one more colour band. `adjust_color brightness: 2.0`
  multiplied it too, so a half-opaque layer came back fully opaque (128 → 256,
  clipped to 255). `relight` composited the map straight over the image and took
  the map's opacity with it: a `#3366cc80` group came back `[14, 20, 37, 255]`
  instead of `[51, 102, 204, 128]`, and a group's empty margin came back painted
  flat grey.
- `relight` changed the picture even where its map was neutral, on anything
  translucent: compositing an opaque map over a translucent pixel leaves
  `(1-ab)·Cs` of the map's own colour behind. With alpha split off, a mid-grey
  map is an exact identity — which is what lets `strength` mean what it says.
- `adjust_color` was the only built-in that changed the band format, handing
  back `float` where it was given `uchar`. Values above 255 survived into the
  next composite and behaved as super-white there.
- `width: :fill` with no parent box to fill invented one. On a canvas with no
  `size:` the root box is `[nil, nil]`, and only percentages checked for that:
  `layer solid: "#f00", width: :fill, height: 50` rendered a 1x50 sliver,
  `width: :fill, height: :fill` rendered 1x1, and a file layer quietly came out
  at its own size. `:fill` is relative to the parent exactly as `"50%"` is, so it
  raises the same `LayoutError` naming the axis it could not resolve.
- `width: :fill` on a group or stack raised `TypeError: :fill can't be coerced
  into Integer` instead of filling. Only layers ever interpreted the sentinel; a
  container passed it through as the box its children measured against, so a
  percentage inside one failed with `NoMethodError: undefined method '*' for an
  instance of Symbol`. Both `group` and `vstack`/`hstack` expose `width:` and
  `height:`, so this was reachable from the documented DSL.

### Removed

- `Loomy::Planner::*`, `Loomy::Ops::*` and `Loomy::Engine::VipsBackend`. The
  operation graph was a second demand-driven layer on top of libvips, which is
  already demand-driven; `Planner::Optimizer` recomputed what `Planner::Builder`
  had already decided and made no measurable difference.
- `template`, `mask` and `artwork` on the canvas. They set a `role:` property
  that nothing read, making them aliases for `layer`.
- Unused accessors: `Layer#gravity`, `Effect#map_source`.
- `Lighting#type`'s `:ambient` default, which matched no blend mode and was read
  by nothing.

## [0.0.1]

- Initial release.
