import
  std/[importutils, unittest],
  necsuspd/[drawlayer, hebitmap],
  necsuspd/stubs/graphics,
  vmath

proc makeLCDItem(z: int16, visible = true): DrawItem =
  return newDrawItem(newImage("t", 4, 4, kColorWhite), z, visible)

proc makeHEItem(z: int16, visible = true): DrawItem =
  return newDrawItem(fromLCDBitmap(newImage("t", 4, 4, kColorWhite)), z, visible)

suite "register / unregister":
  setup:
    resetDrawLayer()

  test "registered item appears in bucket":
    let item = makeLCDItem(0)
    register(item)
    check gDrawLayer[0].len == 1
    check gDrawLayer[0][0] == item

  test "unregister removes item from bucket":
    let item = makeLCDItem(0)
    register(item)
    unregister(item)
    check gDrawLayer[0].len == 0

  test "unregister nil is a no-op":
    unregister(nil)

  test "unregister item that was never registered is a no-op":
    let item = makeLCDItem(0)
    unregister(item)

  test "items at different zIndex land in correct buckets":
    let a = makeLCDItem(0)
    let b = makeLCDItem(2)
    register(a)
    register(b)
    check gDrawLayer[0][0] == a
    check gDrawLayer[2][0] == b

suite "drawSprites":
  setup:
    resetDrawLayer()
    resetFrameBuffer()

  test "hidden item is not drawn":
    let item = makeHEItem(0, visible = false)
    register(item)
    drawSprites()
    check framebufferRow(0)[0] == 'X'

  test "visible HE item is drawn to framebuffer":
    let item = makeHEItem(0, visible = true)
    register(item)
    drawSprites()
    check framebufferRow(0)[0 ..< 4] == "...."

  test "items drawn in ascending zIndex order":
    # z=1 white 4x1, z=0 black 4x1 at same position — z=1 should overwrite z=0
    let black = fromLCDBitmap(newImage("b", 4, 1, kColorBlack))
    let white = fromLCDBitmap(newImage("w", 4, 1, kColorWhite))
    let lo = newDrawItem(black, 0)
    let hi = newDrawItem(white, 1)
    register(lo)
    register(hi)
    drawSprites()
    check framebufferRow(0)[0 ..< 4] == "...."

  test "multiple items at same zIndex draw in insertion order":
    # Two 4-pixel items: first sets cols 0-3, second sets cols 4-7
    let bmp1 = fromLCDBitmap(newImage("a", 4, 1, kColorWhite))
    let bmp2 = fromLCDBitmap(newImage("b", 4, 1, kColorWhite))
    let a = newDrawItem(bmp1, 0)
    let b = newDrawItem(bmp2, 0, pos = ivec2(4, 0))
    register(a)
    register(b)
    drawSprites()
    check framebufferRow(0)[0 ..< 8] == "........"

  test "unregistered item is not drawn":
    let item = makeHEItem(0)
    register(item)
    unregister(item)
    drawSprites()
    check framebufferRow(0)[0] == 'X'

  test "clipped LCD item draws inside its clip rect":
    let item = newDrawItem(newImage("c", 8, 8, kColorWhite), 0, pos = ivec2(10, 20))
    item.clipTo(ivec2(2, 3), ivec2(4, 5))
    register(item)
    discard graphicActions()
    drawSprites()
    check graphicActions() ==
      @[
        "drawMode(drawMode: kDrawModeCopy)", "clear(color: kColorWhite)",
        "setClipRect(x: 12, y: 23, width: 4, height: 5)",
        "drawBitmap(name: c, x: 10, y: 20)", "clearClipRect()",
      ]

  test "unclipped LCD item draws without a clip rect":
    let item = newDrawItem(newImage("c", 8, 8, kColorWhite), 0)
    item.clipTo(ivec2(2, 3), ivec2(4, 5))
    item.unclip()
    register(item)
    discard graphicActions()
    drawSprites()
    check "clearClipRect()" notin graphicActions()

suite "copyPadded":
  privateAccess(DrawItemObj)

  test "HE copies keep their place, and share nothing with the source":
    let item = makeHEItem(3)
    item.moveTo(ivec2(50, 60))
    item.flipY = true
    let copied = item.copyPadded(10)
    check copied.he != item.he
    check copied.dimens == ivec2(24, 24)
    check copied.pos == ivec2(40, 50)
    check copied.zIndex == 3
    check copied.flipY
    check item.dimens == ivec2(4, 4)
    check item.pos == ivec2(50, 60)

  test "LCD copies draw the source inside of the padding":
    let item = makeLCDItem(0)
    item.moveTo(ivec2(50, 60))
    discard graphicActions()
    let copied = item.copyPadded(10)
    check "drawBitmap(anon, name: t, x: 10, y: 10)" in graphicActions()
    check copied.lcd != item.lcd
    check copied.dimens == ivec2(24, 24)
    check copied.pos == ivec2(40, 50)

  test "the clipped region still covers the same pixels":
    let item = makeLCDItem(0)
    item.clipTo(ivec2(1, 2), ivec2(3, 2))
    let copied = item.copyPadded(10)
    check copied.pos + copied.clipPos == item.pos + item.clipPos
    check copied.clipSize == item.clipSize

  test "copies aren't registered":
    resetDrawLayer()
    discard makeHEItem(0).copyPadded(1)
    check gDrawLayer.len == 0

suite "rawBits":
  test "gives access to the pixels that get drawn":
    let (image, mask) = makeHEItem(0).copyPadded(2).rawBits
    check (image.width, image.height, image.rowbytes) == (8'i32, 8'i32, 4'i32)
    check (mask.width, mask.height, mask.rowbytes) == (8'i32, 8'i32, 4'i32)
    for y in 0 ..< 8:
      let expected = if y in 2 .. 5: 0b00111100'u8 else: 0'u8
      check image.data[y * 4] == expected
      check mask.data[y * 4] == expected

suite "setImage from another item":
  privateAccess(DrawItemObj)

  test "shares the image and updates the size":
    for (item, source) in [
      (makeHEItem(0), makeHEItem(0).copyPadded(5)),
      (makeLCDItem(0), makeLCDItem(0).copyPadded(5)),
    ]:
      item.setImage(source)
      check item.dimens == ivec2(14, 14)
      case item.kind
      of dikHE:
        check item.he == source.he
      of dikLCD:
        check item.lcd == source.lcd
