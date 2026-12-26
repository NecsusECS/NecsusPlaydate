import
  std/[bitops, importutils, unittest],
  necsuspd/[anchor, dissolve, drawable, hebitmap],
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

proc count(image: HEBitmap): int =
  for value in image.mask:
    result += value.countSetBits

suite "Dissolve":
  test "About 10% of the pixels are left when done":
    for rate in [3'i32, 4, 5]:
      for seed in 1 .. 20:
        let drawable = newDrawable(128, 128)
        let dissolve = newDissolve(drawable, seed, rate)
        let before = drawable.image.count
        while not dissolve.isDone:
          dissolve.update(drawable)
        check drawable.image.count in before * 6 div 100 .. before * 13 div 100

  test "Pixels only ever vanish, and never move":
    let drawable = newDrawable(37, 20)
    let dissolve = newDissolve(drawable, 7)
    let pixels = drawable.image.data
    while not dissolve.isDone:
      let before = drawable.image.mask
      dissolve.update(drawable)
      for i, value in drawable.image.mask:
        check (value and not before[i]) == 0
      check drawable.image.mask != before
    check drawable.image.data == pixels

  test "Nothing changes once done":
    let drawable = newDrawable(32, 32)
    let dissolve = newDissolve(drawable, 7)
    while not dissolve.isDone:
      dissolve.update(drawable)
    let mask = drawable.image.mask
    dissolve.update(drawable)
    check drawable.image.mask == mask

  test "The same seed gives the same dissolve":
    let a = newDrawable(32, 32)
    let b = newDrawable(32, 32)
    let c = newDrawable(32, 32)
    for (drawable, seed) in [(a, 7), (b, 7), (c, 8)]:
      let dissolve = newDissolve(drawable, seed)
      for _ in 1 .. 5:
        dissolve.update(drawable)
    check a.image.mask == b.image.mask
    check a.image.mask != c.image.mask

  test "The drawable keeps its size and position":
    for anchor in [AnchorTopLeft, AnchorMiddle, AnchorBottomRight]:
      let drawable = newHEDrawable(newWhite(33, 20), 0, anchor)
      let before = drawable.toTopLeft
      discard newDissolve(drawable, 7)
      check drawable.dimens == ivec2(33, 20)
      check drawable.toTopLeft == before

  test "The source image is left alone":
    let source = newWhite(32, 32)
    let drawable = newHEDrawable(source, 0, AnchorTopLeft)
    let dissolve = newDissolve(drawable, 7)
    check drawable.image != source
    while not dissolve.isDone:
      dissolve.update(drawable)
    check source.isOpaque
