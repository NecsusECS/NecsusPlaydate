import dissolve, drawable, explode, necsus, rand

## Blows up an entity, by giving it an `Explosion` and a `Dissolve` and deleting it
## once it has dissolved.
##
## Attach what `prepareExplosion` returns in a swap that also removes the entity's
## `Anim`, which would otherwise draw over the debris. Fold any other changes the
## entity needs into that same swap: in Necsus, every archetype is allocated in full
## the first time an entity enters it, so passing through one on the way to another
## isn't free. Then depend on `deleteExploded` to remove the entity once it is gone.

proc prepareExplosion*(
    drawable: ptr Drawable,
    padding: int32,
    push: ExplosionPush = 2,
    rate: DissolveRate = 4,
    direction: ExplosionDirection = Explode,
): (Explosion, Dissolve) =
  ## Gives a drawable a padded copy of its image to destroy, and returns the effects that
  ## destroy it.
  ## * `padding` is the space added to every side for the debris to fly into. An
  ##   implosion doesn't need any, and collapses more slowly the more it is given
  ## * `push` is how far the pixels at the edge move with each step
  ## * `rate` sets the odds of a pixel vanishing in each step to `1 / 2^rate`
  ## * `direction` picks between an explosion and an implosion
  # The original may belong to a pool, so it has to be returned undamaged. Hiding it
  # rather than removing it leaves it registered, as the pool expects.
  let original = drawable[]
  drawable[] = original.copyPadded(padding)
  original.visible = false
  (
    newExplosion(random().randomUint32.int64, push, direction),
    newDissolve(random().randomUint32.int64, rate),
  )

proc deleteExploded*(
    exploding: FullQuery[(Explosion, Dissolve)], delete: Delete
) {.depends(updateExplosions, updateDissolves).} =
  ## Deletes any entity with both effects once it has dissolved
  for eid, (_, dissolve) in exploding:
    if dissolve.isDone:
      delete(eid)
