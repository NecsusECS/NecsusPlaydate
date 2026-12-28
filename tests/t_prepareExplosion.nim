import
  std/[importutils, options, unittest],
  necsus,
  necsuspd/[anim, dissolve, drawable, explode, explodeEntity, hebitmap, pool],
  vmath,
  helpers

privateAccess(HEBitmapObj)
privateAccess(DrawItemObj)

proc newFrames(): ref seq[HEBitmap] =
  var pixels = newSeq[uint8](4 * 32)
  for value in pixels.mitems:
    value = 0xFF
  new(result)
  result[] = @[newHEBitmap(32, 32, pixels, 4, [], 0, false)]

let frames = newFrames()

proc sheetPool(): AnimSheet {.pooled(1).} =
  let (drawable, anim) = newHESheet(frames, newAnimationDef(), FirstLayer)
  newAnimSheet(drawable, anim)

type Tag = string

proc isRegistered(drawable: Drawable): bool =
  for bucket in gDrawLayer:
    for item in bucket:
      if item == drawable.drawItem:
        return true

proc runner(tick: proc(): void) =
  for _ in 1 .. 4:
    tick()

proc exploder(
    tickId: TickId,
    spawn: FullSpawn[(Tag, Drawable, Anim, Handle[AnimSheet])],
    eid: Local[EntityId],
    original: Local[Drawable],
    current: Local[Drawable],
    child: Local[Drawable],
    find: Lookup[(Drawable, Option[Anim], Option[Explosion], Option[Dissolve])],
    findDrawable: Lookup[(ptr Drawable,)],
    swap: Swap[(Explosion, Dissolve), (Anim,)],
    delete: Delete,
) =
  case tickId().int
  of 1:
    let (sheet, handle) = sheetPool()
    sheet.drawable.offset = ivec2(3, 4)
    child := newHEDrawable(frames[0], FirstLayer, AnchorMiddle)
    sheet.drawable.link = child.getOrRaise
    original := sheet.drawable
    eid := spawn.with("pooled", sheet.drawable, sheet.anim, handle)
    let (drawable) = findDrawable(eid.getOrRaise).get
    eid.getOrRaise.swap(drawable.prepareExplosion(padding = 8))
  of 2:
    let (drawable, anim, explosion, dissolve) = find(eid.getOrRaise).get
    let before = original.getOrRaise
    current := drawable
    test "The effects can replace the animation in one swap":
      check anim.isNone
      check explosion.isSome
      check dissolve.isSome
    test "The entity gets its own drawable, in the same place":
      check drawable != before
      check drawable.isRegistered
      check drawable.visible
      check not before.visible
      check drawable.dimens == ivec2(48, 48)
      check drawable.toTopLeft == before.toTopLeft - ivec2(8, 8)
      check drawable.zIndex == before.zIndex
      check drawable.link == child.getOrRaise
  of 3:
    let (drawable, _, _, _) = find(eid.getOrRaise).get
    test "The effects run on the copy":
      check drawable == current.getOrRaise
      let image = drawable.drawItem.he
      var white = 0
      for value in image.mask:
        if value == 0xFF:
          white += 1
      check white < 32 * 4
    delete(eid.getOrRaise)
  else:
    test "The pool gets back an undamaged drawable":
      check not original.getOrRaise.isRegistered
      let (sheet, handle) = sheetPool()
      check sheet.drawable == original.getOrRaise
      check sheet.drawable.isRegistered
      check sheet.drawable.visible
      check sheet.drawable.dimens == ivec2(32, 32)
      check sheet.drawable.drawItem.he == frames[0]
      check frames[0].isOpaque

proc testApp() {.
  necsus(runner, [~exploder, ~updateExplosions, ~updateDissolves], newNecsusConf())
.}

testApp()
