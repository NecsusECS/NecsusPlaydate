import drawable, drawlayer, necsus, std/random

## Explodes a bitmap by tearing it apart in place, 32 pixels at a time.
##
## Each step cuts every row at a random point and slides the two halves away from
## the cut. A pixel `d` from the center is pushed outward with a probability
## proportional to `d`, so a uniformly random cut is all it takes to get an average
## speed that grows with distance. The same is then done vertically, in strips 8
## pixels wide.
##
## This only moves pixels, so it never finishes by itself. Combine it with a `Dissolve`
## to have the debris vanish, and to know when to remove the entity.

const StripWidth = 8'i32

type
  ExplosionPush* = range[1'i32 .. 31'i32]
    ## How far the pixels at the edge of the image move with each step

  Explosion* = ref object
    ## Explodes the image in a `Drawable`, in place. The drawable must keep the image
    ## that `newExplosion` gave it, as any other would be damaged for all of its users
    rng: Rand
    push: ExplosionPush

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

proc splitRow(bits: RawBits, y, cut, push: int32) =
  ## Slides the pixels before `cut` left, and the pixels from it onward right
  let row = bits.row(y)
  let words = (bits.width + 31) div 32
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
    let keepLeft = leading(cut - push - start)
    let keepRight = not leading(cut + push - start)
    # Pixels pushed into the row's padding would otherwise be able to come back
    let inBounds = leading(bits.width - start)
    row[i] = bswap32(((toLeft and keepLeft) or (toRight and keepRight)) and inBounds)
    prev = current
    current = next

proc splitStrip(bits: RawBits, strip, cut, push: int32) =
  ## Slides the rows of a strip above `cut` up, and the rows from it onward down
  let stride = bits.rowbytes
  let data = cast[ptr UncheckedArray[uint8]](addr bits.data[strip])
  for y in 0'i32 ..< cut - push:
    data[y * stride] = data[(y + push) * stride]
  for y in countdown(bits.height - 1, cut + push):
    data[y * stride] = data[(y - push) * stride]
  for y in max(cut - push, 0) ..< min(cut + push, bits.height):
    data[y * stride] = 0

proc newExplosion*(seed: int64, push: ExplosionPush = 2): Explosion =
  ## Creates an explosion without touching any drawable, for when it already has its own
  ## copy of its image.
  Explosion(rng: initRand(seed), push: push)

proc newExplosion*(
    drawable: Drawable, padding: int32, seed: int64, push: ExplosionPush = 2
): Explosion =
  ## Replaces the image in a drawable with a copy that can be torn apart. The larger
  ## image stays centered on the original.
  ## * `padding` is the space added to every side for the debris to fly into
  drawable.setImage(drawable.drawItem.copyPadded(padding))
  newExplosion(seed, push)

proc update*(explosion: Explosion, drawable: Drawable) =
  ## Advances the explosion by one frame. `drawable` must be the one it was created with
  let (image, mask) = drawable.drawItem.rawBits
  assert(image.width == mask.width and image.height == mask.height)
  let push = explosion.push

  for y in 0'i32 ..< mask.height:
    let cut = explosion.rng.below(mask.width + 1)
    image.splitRow(y, cut, push)
    mask.splitRow(y, cut, push)

  for strip in 0'i32 ..< (mask.width + StripWidth - 1) div StripWidth:
    let cut = explosion.rng.below(mask.height + 1)
    image.splitStrip(strip, cut, push)
    mask.splitStrip(strip, cut, push)

proc updateExplosions*(explosions: Query[(Explosion, Drawable)]) =
  for (explosion, drawable) in explosions:
    explosion.update(drawable)
