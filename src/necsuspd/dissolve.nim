import drawable, drawlayer, necsus, std/[bitops, random]

## Dissolves a bitmap by clearing random pixels in its mask, 32 at a time.

const NoiseWords = 64

type
  DissolveRate* = range[1'i32 .. 8'i32]
    ## The odds of a pixel vanishing in each step, as `1 / 2^rate`

  NoiseTable = array[DissolveRate, array[NoiseWords, uint32]]

  Dissolve* = ref object
    ## Dissolves the image in a `Drawable`, in place. The drawable must keep the image
    ## that `newDissolve` gave it, as any other would be damaged for all of its users
    rng: Rand
    frame, frames: int32
    rate: DissolveRate

proc framesUntilGone(rate: DissolveRate): int32 =
  ## How many steps it takes to clear 90% of the pixels
  let survival = 1'f32 - 1'f32 / float32(1 shl rate)
  var remaining = 1'f32
  while remaining > 0.1'f32:
    remaining *= survival
    result += 1

proc buildNoise(): NoiseTable =
  ## Clears an exact number of bits, rather than each one at random, so that pixels
  ## vanish at precisely the rate `framesUntilGone` expects
  var rng = initRand(1)
  for rate, words in result.mpairs:
    for word in words.mitems:
      word = high(uint32)
    var remaining = (NoiseWords * 32) shr rate
    while remaining > 0:
      let bit = rng.rand(NoiseWords * 32 - 1)
      if words[bit div 32].testBit(bit mod 32):
        words[bit div 32].clearBit(bit mod 32)
        remaining -= 1

const Noise = buildNoise()
  ## For each dissolve rate, words with `1 / 2^rate` of their bits cleared

proc dissolveRow(dissolve: Dissolve, mask: RawBits, y: int32) =
  ## Starting each row somewhere else in the noise, and rotating it, hides that the
  ## noise is reused
  let row = mask.row(y)
  let random = dissolve.rng.rand(uint32)
  let offset = int32(random.bitsliced(26 .. 31))
  let rotation = int32(random.bitsliced(16 .. 20))
  for i in 0'i32 ..< (mask.width + 31) div 32:
    let noise = Noise[dissolve.rate][(offset + i) and (NoiseWords - 1)]
    row[i] = row[i] and rotateLeftBits(noise, rotation)

proc newDissolve*(seed: int64, rate: DissolveRate = 4): Dissolve =
  ## Creates a dissolve without touching any drawable, for effects that have already
  ## given theirs a copy of its image.
  ## * `rate` sets the odds of a pixel vanishing in each step to `1 / 2^rate`
  Dissolve(rng: initRand(seed), frames: framesUntilGone(rate), rate: rate)

proc newDissolve*(drawable: Drawable, seed: int64, rate: DissolveRate = 4): Dissolve =
  ## Replaces the image in a drawable with a copy that can be dissolved.
  ## * `rate` sets the odds of a pixel vanishing in each step to `1 / 2^rate`
  drawable.setImage(drawable.drawItem.copyPadded(0))
  newDissolve(seed, rate)

proc isDone*(dissolve: Dissolve): bool =
  ## Whether about 90% of the pixels are gone
  dissolve.frame >= dissolve.frames

proc update*(dissolve: Dissolve, drawable: Drawable) =
  ## Advances the dissolve by one frame. `drawable` must be the one it was created with
  if not dissolve.isDone:
    let mask = drawable.drawItem.rawBits.mask
    for y in 0'i32 ..< mask.height:
      dissolve.dissolveRow(mask, y)
    dissolve.frame += 1

proc updateDissolves*(dissolves: Query[(Dissolve, Drawable)]) =
  for (dissolve, drawable) in dissolves:
    dissolve.update(drawable)
