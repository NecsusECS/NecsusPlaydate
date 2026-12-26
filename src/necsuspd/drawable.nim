import
  import_playdate,
  positioned,
  necsus,
  vmath,
  viewport,
  util,
  vec_tools,
  anchor,
  drawlayer,
  hebitmap,
  std/[strformat]

export drawlayer, hebitmap, anchor

type
  ZIndexValue* = SomeInteger or enum

  AssetTable*[A] = concept table
    table.asset(A) is LCDBitmap
    table.heAsset(A) is HEBitmap

  DrawableObj* = object
    anchorOffset: IVec2
    manualOffset: IVec2
    absolutePos: bool
    link: Drawable
    drawItem*: DrawItem
    stale: bool ## Set so `moveDrawables` re-places it
    placedPos, placedViewport: IVec2 ## The position and viewport last used

  Drawable* = ref DrawableObj

proc offsetFix*(img: LCDBitmap, anchor: Anchor): IVec2 =
  return
    anchor.offset +
    anchor.lock.resolveFromCenter(img.getSize.width.int32, img.getSize.height.int32)

proc offsetFix*(img: HEBitmap, anchor: Anchor): IVec2 =
  return anchor.offset + anchor.lock.resolveFromCenter(img.size.x, img.size.y)

proc offsetFix*(d: Drawable | ptr Drawable, anchor: Anchor): IVec2 =
  let w = d.drawItem.width.int32
  let h = d.drawItem.height.int32
  return anchor.offset + anchor.lock.resolveFromCenter(w, h)

proc `=copy`(x: var DrawableObj, y: DrawableObj) {.error.}

proc `=sink`(x: var DrawableObj, y: DrawableObj) {.error.}

proc `=destroy`(d: DrawableObj) {.warning[Effect]: off.} =
  unregister(d.drawItem)

proc width*(d: Drawable | ptr Drawable): auto =
  d.drawItem.width

proc height*(d: Drawable | ptr Drawable): auto =
  d.drawItem.height

proc visible*(d: Drawable | ptr Drawable): bool {.inline.} =
  d.drawItem.visible

proc `visible=`*(d: Drawable | ptr Drawable, visible: bool) {.inline.} =
  d.drawItem.visible = visible

proc flipY*(d: Drawable | ptr Drawable): bool {.inline.} =
  d.drawItem.flipY

proc `flipY=`*(d: Drawable | ptr Drawable, v: bool) {.inline.} =
  d.drawItem.flipY = v

proc inverted*(d: Drawable | ptr Drawable): bool {.inline.} =
  d.drawItem.inverted

proc `inverted=`*(d: Drawable | ptr Drawable, v: bool) {.inline.} =
  d.drawItem.inverted = v

proc clipTo*(d: Drawable | ptr Drawable, pos, size: IVec2) {.inline.} =
  d.drawItem.clipTo(pos, size)

proc zIndex*(d: Drawable | ptr Drawable): int16 {.inline.} =
  d.drawItem.zIndex

proc `zIndex=`*(d: Drawable | ptr Drawable, index: auto) {.inline.} =
  if d.drawItem != nil:
    unregister(d.drawItem)
    d.drawItem.zIndex = index.int16
    register(d.drawItem)

proc offset*(d: Drawable | ptr Drawable): IVec2 {.inline.} =
  d.manualOffset

proc `offset=`*(d: Drawable | ptr Drawable, offset: IVec2) {.inline.} =
  d.manualOffset = offset
  d.stale = true

proc anchorOffset*(d: Drawable | ptr Drawable): IVec2 {.inline.} =
  d.anchorOffset

proc `anchorOffset=`*(d: Drawable | ptr Drawable, offset: IVec2) {.inline.} =
  d.anchorOffset = offset
  d.stale = true

proc remove*(d: Drawable | ptr Drawable) =
  unregister(d.drawItem)

proc add*(d: Drawable | ptr Drawable) =
  register(d.drawItem)

proc getImage*(d: Drawable | ptr Drawable): var LCDBitmap {.inline.} =
  return d.drawItem.getImage

proc getBitmapMask*(d: Drawable | ptr Drawable): LCDBitmap {.inline.} =
  return d.getImage.getBitmapMask

proc markDirty*(d: Drawable | ptr Drawable) {.inline.} =
  discard

proc setBitmapMask*(
    d: Drawable,
    img: LCDBitmap = playdate.graphics.newBitmap(d.width, d.height, kColorWhite),
) =
  discard d.getImage.setBitmapMask(img)

proc setImage*(d: Drawable, img: LCDBitmap) {.inline.} =
  d.drawItem.setImage(img)
  d.stale = true

proc setImage*(d: Drawable, img: HEBitmap) {.inline.} =
  d.drawItem.setImage(img)
  d.stale = true

proc setImage*(d: Drawable, source: DrawItem) {.inline.} =
  d.drawItem.setImage(source)
  d.stale = true

iterator linked*(d: Drawable): Drawable {.inline.} =
  var current {.cursor.} = d
  while current != nil:
    yield current
    current = current.link

proc link*(d: Drawable): Drawable {.inline.} =
  d.link

proc `link=`*(parent, child: Drawable) {.inline.} =
  assert(parent.link == nil)
  assert(child != nil)
  when compileOption("assertions"):
    for d in child.linked:
      assert(addr(d[]) != addr(parent[]))
  parent.link = child
  parent.stale = true

proc dimens*(d: Drawable | ptr Drawable): IVec2 {.inline.} =
  return ivec2(d.width.int32, d.height.int32)

proc toTopLeft*(d: Drawable | ptr Drawable): IVec2 {.inline.} =
  return -(d.dimens div 2) + d.anchorOffset + d.manualOffset

proc hidden*(d: Drawable): auto =
  d.drawItem.visible = false
  return d

proc resetPooledValue*(d: Drawable) =
  unregister(d.drawItem)

proc restorePooledValue*(d: Drawable) =
  register(d.drawItem)
  d.drawItem.visible = true

proc `$`*(d: Drawable): string =
  {.cast(gcsafe).}:
    let isVisible = if d.drawItem.visible: "visible" else: "hidden"
    return
      fmt"Drawable(({d.drawItem.pos.x}, {d.drawItem.pos.y}), {isVisible}, zIndex={d.drawItem.zIndex})"

proc newBitmapDrawable*(
    img: LCDBitmap,
    zIndex: ZIndexValue,
    anchor: AnchorPosition,
    absolutePos: bool = false,
): Drawable =
  result = Drawable(
    anchorOffset: offsetFix(img, anchor.toAnchor),
    absolutePos: absolutePos,
    stale: true,
    drawItem: newDrawItem(img, zIndex),
  )
  register(result.drawItem)

proc newHEDrawable*(
    img: HEBitmap,
    zIndex: ZIndexValue,
    anchor: AnchorPosition,
    absolutePos: bool = false,
): Drawable =
  result = Drawable(
    anchorOffset: offsetFix(img, anchor.toAnchor),
    absolutePos: absolutePos,
    stale: true,
    drawItem: newDrawItem(img, zIndex),
  )
  register(result.drawItem)

proc copyPadded*(d: Drawable, padding: int32): Drawable =
  ## Creates a drawable that looks the same and is in the same place, but has its own
  ## copy of the image with `padding` transparent pixels on every side. Anything linked
  ## to the original is linked to the copy as well, rather than being copied.
  result = Drawable(
    anchorOffset: d.anchorOffset,
    manualOffset: d.manualOffset,
    absolutePos: d.absolutePos,
    link: d.link,
    stale: true,
    drawItem: d.drawItem.copyPadded(padding),
  )
  register(result.drawItem)

proc newAssetDrawable*[A](
    assets: SharedOrT[AssetTable[A]],
    asset: A,
    anchor: AnchorPosition,
    zIndex: ZIndexValue,
    absolutePos: bool = false,
): Drawable =
  newHEDrawable(
    assets.unwrap.heAsset(asset),
    anchor = anchor,
    zIndex = zIndex,
    absolutePos = absolutePos,
  )

proc newBlankDrawable*(
    width, height: int32,
    zIndex: ZIndexValue,
    anchor: AnchorPosition,
    color: LCDColor = kColorWhite,
    absolutePos: bool = false,
): Drawable =
  return newBitmapDrawable(
    playdate.graphics.newBitmap(width, height, color), zIndex, anchor, absolutePos
  )

template newBlankDrawable*(
    width, height: int,
    zIndex: ZIndexValue,
    anchor: AnchorPosition,
    color: LCDColor = kColorWhite,
    absolutePos: bool = false,
): Drawable =
  newBlankDrawable(width.int32, height.int32, zIndex, anchor, color, absolutePos)

proc isStale(d: Drawable): bool {.inline.} =
  for linked in d.linked:
    if linked.stale:
      return true

proc moveDrawables*(
    drawables: Query[(ptr Drawable, Positioned)],
    viewport: Shared[ViewPort],
    viewportTweaks: Query[(ViewPortTweak,)],
) =
  var vp = viewport.get()
  for (tweak) in viewportTweaks:
    vp += tweak

  let viewportOffset = ivec2(vp.x, vp.y)
  let noViewport = ivec2(0, 0)
  for (parent, pos) in drawables:
    let posIVec = pos.toIVec2
    if parent.placedPos == posIVec and parent.placedViewport == viewportOffset and
        not parent[].isStale:
      continue
    parent.placedPos = posIVec
    parent.placedViewport = viewportOffset
    for d in parent[].linked:
      d.stale = false
      let vpOff = if d.absolutePos: noViewport else: viewportOffset
      let absolutePos = posIVec + d.anchorOffset + d.manualOffset - vpOff
      d.drawItem.moveTo(absolutePos - d.drawItem.dimens div 2)
