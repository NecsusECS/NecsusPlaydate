import anim, dissolve, drawable, explode, necsus, rand, util

## Blows up an animated entity, by replacing its animation with an `Explosion` and a
## `Dissolve`.

type ExplodeEntity* = object ## An event that causes an entity to explode
  entityId*: EntityId
  padding*: int32
  push*: ExplosionPush
  rate*: DissolveRate

proc explodeEntity*(
    entityId: EntityId, padding: int32, push: ExplosionPush = 2, rate: DissolveRate = 4
): ExplodeEntity =
  ## * `padding` is the space added to every side for the debris to fly into
  ## * `push` is how far the pixels at the edge move with each step
  ## * `rate` sets the odds of a pixel vanishing in each step to `1 / 2^rate`
  ExplodeEntity(entityId: entityId, padding: padding, push: push, rate: rate)

proc deleteExploded*(
    exploding: FullQuery[(Explosion, Dissolve)], delete: Delete
) {.depends(updateExplosions, updateDissolves).} =
  ## Deletes any entity with both effects once it has dissolved
  for eid, (_, dissolve) in exploding:
    if dissolve.isDone:
      delete(eid)

proc explodeEntities*(
    event: ExplodeEntity,
    find: Lookup[(ptr Drawable, Anim)],
    swap: Swap[(Explosion, Dissolve), (Anim,)],
) {.eventSys, depends(deleteExploded).} =
  ## Starts exploding an entity, which is deleted once it has dissolved. Those without
  ## an animation are ignored, which includes any that are already exploding.
  for (drawable, _) in find(event.entityId).items:
    # The original may belong to a pool, so it has to be returned undamaged. Hiding it
    # rather than removing it leaves it registered, as the pool expects.
    let original = drawable[]
    drawable[] = original.copyPadded(event.padding)
    original.visible = false
    event.entityId.swap(
      (
        newExplosion(random().randomUint32.int64, event.push),
        newDissolve(random().randomUint32.int64, event.rate),
      )
    )
