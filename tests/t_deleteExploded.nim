import
  std/[options, unittest],
  necsus,
  necsuspd/[anim, dissolve, drawable, explode, explodeEntity, hebitmap],
  helpers

# Separate from `t_explodeEntity`, as two apps in one module can't share an event system

proc newFrames(): ref seq[HEBitmap] =
  var pixels = newSeq[uint8](4 * 32)
  for value in pixels.mitems:
    value = 0xFF
  new(result)
  result[] = @[newHEBitmap(32, 32, pixels, 4, [], 0, false)]

let frames = newFrames()

type Tag = string

const LastTick = 12

proc runner(tick: proc(): void) =
  for _ in 1 .. LastTick:
    tick()

proc startExplosion(
    tickId: TickId,
    spawn: FullSpawn[(Tag, Drawable, Anim)],
    spawnDissolve: Spawn[(Tag, Drawable, Dissolve)],
    explode: Outbox[ExplodeEntity],
) =
  if tickId() == 1:
    let (drawable, anim) = newHESheet(frames, newAnimationDef(), FirstLayer)
    explode(explodeEntity(spawn.with("exploding", drawable, anim), 8, rate = 1))
    let other = newHEDrawable(frames[0], FirstLayer, AnchorMiddle)
    spawnDissolve.with("dissolving", other, newDissolve(other, 1, 1))

proc checkDeleted(
    tickId: TickId,
    exploding: Query[(Explosion, Dissolve)],
    dissolving: Query[(Dissolve, Not[Explosion])],
    sawExploding: Local[int],
) =
  for (_, dissolve) in exploding:
    # Anything that is done should have been deleted already
    check not dissolve.isDone
    sawExploding := sawExploding.get(0) + 1
  if tickId() == LastTick:
    test "Entities are deleted once they have dissolved, and not before":
      # Half the pixels vanish each frame, so the fourth leaves less than 10%
      check sawExploding.get(0) in 3 .. 4
      check exploding.len == 0
    test "Entities that only dissolve are not deleted":
      check dissolving.len == 1
      for (dissolve, _) in dissolving:
        check dissolve.isDone

proc testApp() {.
  necsus(runner, [~startExplosion, ~explodeEntities, ~checkDeleted], newNecsusConf())
.}

testApp()
