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
    spawnStill: FullSpawn[(Tag, Drawable)],
    eid: Local[EntityId],
    original: Local[Drawable],
    current: Local[Drawable],
    child: Local[Drawable],
    find: Lookup[(Drawable, Option[Anim], Option[Explosion], Option[Dissolve])],
    explode: Outbox[ExplodeEntity],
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
    explode(explodeEntity(eid.getOrRaise, padding = 8))
    # Has no animation, so should be left alone
    explode(explodeEntity(spawnStill.with("still", newDrawable("a", 8, 8)), 8))
  of 2:
    let (drawable, anim, explosion, dissolve) = find(eid.getOrRaise).get
    let before = original.getOrRaise
    current := drawable
    test "The animation is swapped for the effects":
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
    # Already exploding, so this should do nothing
    explode(explodeEntity(eid.getOrRaise, padding = 8))
  of 3:
    let (drawable, _, _, _) = find(eid.getOrRaise).get
    test "Exploding twice does not restart the explosion":
      check drawable == current.getOrRaise
      check drawable.dimens == ivec2(48, 48)
    test "The effects run":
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

proc stillAlive(tickId: TickId, still: Query[(Tag, Drawable, Not[Explosion])]) =
  if tickId() == 4:
    test "Entities without an animation are ignored":
      check still.len == 1
      for (_, drawable, _) in still:
        check drawable.dimens == ivec2(8, 8)

proc testApp() {.
  necsus(runner, [~exploder, ~explodeEntities, ~stillAlive], newNecsusConf())
.}

testApp()
