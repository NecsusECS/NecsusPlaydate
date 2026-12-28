import drawable, drawlayer, necsus, std/random

## Explodes a bitmap by tearing it apart in place, 32 pixels at a time.
##
## Each step cuts every row at a random point and slides the two halves away from
## the cut. A pixel `d` from the center is pushed outward with a probability
## proportional to `d`, so a uniformly random cut is all it takes to get an average
## speed that grows with distance. The same is then done vertically, in strips 8
## pixels wide.
##
## An implosion slides the two halves toward the cut instead, which pulls pixels inward
## at that same average speed. Whatever is pushed past the cut is lost, so the image
## shrinks toward its center.
##
## This only moves pixels, so it never finishes by itself. Combine it with a `Dissolve`
## to have the debris vanish, and to know when to remove the entity.

const StripWidth = 8'i32

type
  ExplosionPush* = range[1'i32 .. 31'i32]
    ## How far the pixels at the edge of the image move with each step

  ExplosionDirection* = enum
    Explode ## Pixels fly away from the center
    Implode ## Pixels are pulled toward the center

  Explosion* = ref object
    ## Explodes the image in a `Drawable`, in place. The drawable must keep the image
    ## that `newExplosion` gave it, as any other would be damaged for all of its users
    rng: Rand
    push: ExplosionPush
    direction: ExplosionDirection

proc below(rng: var Rand, limit: int32): int32 {.inline.} =
  ## A number in `0 ..< limit`. Asking `rand` for a range does the same, but needs two
  ## 64-bit divisions, which the device has to do in software
  int32((uint64(rng.rand(uint32)) * uint64(limit)) shr 32)

proc leading(count: int32): uint32 {.inline.} =
  ## A word with the leftmost `count` pixels set
  if count <= 0:
    0'u32
  elif count >= 32:
    high(uint32)
  else:
    not (high(uint32) shr count)

proc slideRow(
    bits: RawBits, y, cut, push: int32, direction: static ExplosionDirection
) =
  ## Slides the pixels on either side of `cut` away from it, or toward it
  let row = bits.row(y)
  let words = (bits.width + 31) div 32
  when direction == Implode:
    # Anything stored in the row's padding would otherwise slide into view
    row[words - 1] = row[words - 1] and bswap32(leading(bits.width - (words - 1) * 32))
  var prev = 0'u32
  var current = bswap32(row[0])
  for i in 0'i32 ..< words:
    let next =
      if i + 1 < words:
        bswap32(row[i + 1])
      else:
        0'u32
    let start = i * 32
    let toLeft = (current shl push) or (next shr (32 - push))
    let toRight = (current shr push) or (prev shl (32 - push))
    let slid =
      when direction == Explode:
        # Moving apart leaves a gap on both sides of the cut
        (toLeft and leading(cut - push - start)) or
          (toRight and not leading(cut + push - start))
      else:
        let beforeCut = leading(cut - start)
        (toRight and beforeCut) or (toLeft and not beforeCut)
    # Pixels pushed into the row's padding would otherwise be able to come back
    row[i] = bswap32(slid and leading(bits.width - start))
    prev = current
    current = next

proc slideStrip(
    bits: RawBits, strip, cut, push: int32, direction: static ExplosionDirection
) =
  ## Slides the rows of a strip on either side of `cut` away from it, or toward it
  let stride = bits.rowbytes
  let height = bits.height
  let data = cast[ptr UncheckedArray[uint8]](addr bits.data[strip])

  template copyFrom(rows: untyped, offset: int32) =
    # `rows` must run toward the offset, so that each row is read before it is replaced
    for y in rows:
      data[y * stride] = data[(y + offset) * stride]

  template clear(rows: untyped) =
    for y in rows:
      data[y * stride] = 0

  when direction == Explode:
    copyFrom(0'i32 ..< cut - push, push)
    copyFrom(countdown(height - 1, cut + push), -push)
    clear(max(cut - push, 0) ..< min(cut + push, height))
  else:
    copyFrom(countdown(cut - 1, push), -push)
    copyFrom(cut ..< height - push, push)
    clear(0'i32 ..< min(push, cut))
    clear(max(cut, height - push) ..< height)

proc newExplosion*(
    seed: int64, push: ExplosionPush = 2, direction: ExplosionDirection = Explode
): Explosion =
  ## Creates an explosion without touching any drawable, for when it already has its own
  ## copy of its image.
  Explosion(rng: initRand(seed), push: push, direction: direction)

proc newExplosion*(
    drawable: Drawable,
    padding: int32,
    seed: int64,
    push: ExplosionPush = 2,
    direction: ExplosionDirection = Explode,
): Explosion =
  ## Replaces the image in a drawable with a copy that can be torn apart. The larger
  ## image stays centered on the original.
  ## * `padding` is the space added to every side for the debris to fly into. An
  ##   implosion doesn't need any, and collapses more slowly the more it is given
  drawable.setImage(drawable.drawItem.copyPadded(padding))
  newExplosion(seed, push, direction)

proc slide(
    explosion: Explosion, image, mask: RawBits, direction: static ExplosionDirection
) =
  ## Moves every row and then every strip. The direction is static to keep it from being
  ## checked in the inner loops
  let push = explosion.push

  for y in 0'i32 ..< mask.height:
    let cut = explosion.rng.below(mask.width + 1)
    image.slideRow(y, cut, push, direction)
    mask.slideRow(y, cut, push, direction)

  for strip in 0'i32 ..< (mask.width + StripWidth - 1) div StripWidth:
    let cut = explosion.rng.below(mask.height + 1)
    image.slideStrip(strip, cut, push, direction)
    mask.slideStrip(strip, cut, push, direction)

proc update*(explosion: Explosion, drawable: Drawable) =
  ## Advances the explosion by one frame. `drawable` must be the one it was created with
  let (image, mask) = drawable.drawItem.rawBits
  assert(image.width == mask.width and image.height == mask.height)
  case explosion.direction
  of Explode:
    explosion.slide(image, mask, Explode)
  of Implode:
    explosion.slide(image, mask, Implode)

proc updateExplosions*(explosions: Query[(Explosion, Drawable)]) =
  for (explosion, drawable) in explosions:
    explosion.update(drawable)
