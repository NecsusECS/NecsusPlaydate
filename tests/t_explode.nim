import
  std/[bitops, importutils, unittest],
  necsuspd/[anchor, dissolve, drawable, explode, hebitmap],
  vmath

privateAccess(HEBitmapObj)
privateAccess(DrawItemObj)

proc newWhite(width, height: int32): HEBitmap =
  ## An opaque bitmap with every pixel white
  let rowbytes = (width + 7) div 8
  var pixels = newSeq[uint8](rowbytes * height)
  for value in pixels.mitems:
    value = 0xFF
  newHEBitmap(width, height, pixels, rowbytes, [], 0, false)

proc newDrawable(width, height: int32): Drawable =
  newHEDrawable(newWhite(width, height), 0, AnchorMiddle)

proc image(drawable: Drawable): HEBitmap =
  drawable.drawItem.he

proc isOpaqueAt(image: HEBitmap, x, y: int32): bool =
  image.mask[y * image.rowbytes + x div 8].testBit(7 - x mod 8)

proc count(image: HEBitmap): int =
  for value in image.mask:
    result += value.countSetBits

proc spread(image: HEBitmap): float =
  ## The average distance of each pixel from the center, along both axes
  for y in 0'i32 ..< image.size.y:
    for x in 0'i32 ..< image.size.x:
      if image.isOpaqueAt(x, y):
        result += abs(x - image.size.x div 2).float + abs(y - image.size.y div 2).float
  result /= image.count.float

suite "Explode":
  test "Combined with a dissolve, about 10% of the pixels are left when done":
    for rate in [3'i32, 4, 5]:
      for seed in 1 .. 20:
        let drawable = newDrawable(128, 128)
        let explosion = newExplosion(drawable, 192, seed, push = 1)
        let dissolve = newDissolve(seed, rate)
        let before = drawable.image.count
        while not dissolve.isDone:
          explosion.update(drawable)
          dissolve.update(drawable)
        check drawable.image.count in before * 6 div 100 .. before * 13 div 100

  test "Pixels can leave the image":
    for seed in 1 .. 20:
      let drawable = newDrawable(100, 70)
      let explosion = newExplosion(drawable, 0, seed)
      for _ in 1 .. 40:
        explosion.update(drawable)
      check drawable.image.count < 100 * 70 div 2

  test "Pixels move outward":
    for seed in 1 .. 20:
      let drawable = newDrawable(32, 32)
      let explosion = newExplosion(drawable, 48, seed)
      let before = drawable.image.spread
      for _ in 1 .. 20:
        explosion.update(drawable)
      check drawable.image.spread > before * 1.2

  test "The image and mask move together":
    # Every opaque pixel starts white, so any black one has been separated from its mask
    for push in [1'i32, 7, 31]:
      let drawable = newDrawable(32, 32)
      let explosion = newExplosion(drawable, 48, 99, push = push)
      for _ in 1 .. 10:
        explosion.update(drawable)
        for i, value in drawable.image.mask:
          check (value and not drawable.image.data[i]) == 0

  test "Pixels never enter the storage past the end of a row":
    let drawable = newDrawable(37, 20)
    let explosion = newExplosion(drawable, 0, 5, push = 3)
    for _ in 1 .. 40:
      explosion.update(drawable)
      for y in 0'i32 ..< 20:
        for x in 37'i32 ..< 64:
          check not drawable.image.isOpaqueAt(x, y)

  test "Images smaller than the push distance":
    let drawable = newDrawable(5, 3)
    newExplosion(drawable, 0, 0, push = 31).update(drawable)
    check drawable.image.count == 0

  test "The same seed gives the same explosion":
    let a = newDrawable(32, 32)
    let b = newDrawable(32, 32)
    let c = newDrawable(32, 32)
    for (drawable, seed) in [(a, 7), (b, 7), (c, 8)]:
      let explosion = newExplosion(drawable, 16, seed)
      for _ in 1 .. 5:
        explosion.update(drawable)
    check a.image.mask == b.image.mask
    check a.image.mask != c.image.mask

  test "The source image is left alone":
    let source = newWhite(32, 32)
    let pixels = source.data
    let drawable = newHEDrawable(source, 0, AnchorTopLeft)
    let explosion = newExplosion(drawable, 48, 7)
    check drawable.image != source
    check drawable.dimens == ivec2(128, 128)
    for _ in 1 .. 40:
      explosion.update(drawable)
    check source.isOpaque
    check source.data == pixels

  test "The larger image stays centered on the original, whatever the anchor":
    for anchor in [AnchorTopLeft, AnchorMiddle, AnchorBottomRight]:
      for size in [32'i32, 33]:
        let drawable = newHEDrawable(newWhite(size, size), 0, anchor)
        let before = drawable.toTopLeft
        discard newExplosion(drawable, 20, 7)
        check drawable.toTopLeft == before - ivec2(20, 20)

suite "Implode":
  test "Pixels move inward":
    for seed in 1 .. 20:
      let drawable = newDrawable(64, 64)
      let implosion = newExplosion(drawable, 0, seed, direction = Implode)
      let before = drawable.image.spread
      for _ in 1 .. 20:
        implosion.update(drawable)
      check drawable.image.count > 0
      check drawable.image.spread < before * 0.6

  test "Pixels gather at the center":
    for seed in 1 .. 20:
      let drawable = newDrawable(64, 64)
      let implosion = newExplosion(drawable, 0, seed, direction = Implode)
      for _ in 1 .. 15:
        implosion.update(drawable)
      var total = vec2(0, 0)
      for y in 0'i32 ..< 64:
        for x in 0'i32 ..< 64:
          if drawable.image.isOpaqueAt(x, y):
            total += vec2(x.float32, y.float32)
      let middle = total / drawable.image.count.float32
      check abs(middle.x - 31.5) < 5
      check abs(middle.y - 31.5) < 5

  test "The image and mask move together":
    for push in [1'i32, 7, 31]:
      let drawable = newDrawable(32, 32)
      let implosion = newExplosion(drawable, 16, 99, push, Implode)
      for _ in 1 .. 10:
        implosion.update(drawable)
        for i, value in drawable.image.mask:
          check (value and not drawable.image.data[i]) == 0

  test "Storage past the end of a row is never pulled in":
    let drawable = newDrawable(37, 20)
    let implosion = newExplosion(drawable, 0, 5, push = 3, direction = Implode)
    for value in drawable.image.mask.mitems:
      value = 0
    for y in 0'i32 ..< 20:
      for x in 37'i32 ..< 64:
        drawable.image.mask[y * drawable.image.rowbytes + x div 8].setBit(7 - x mod 8)
    for _ in 1 .. 40:
      implosion.update(drawable)
      check drawable.image.count == 0

  test "Images smaller than the push distance":
    let drawable = newDrawable(5, 3)
    newExplosion(drawable, 0, 0, push = 31, direction = Implode).update(drawable)
    check drawable.image.count == 0
