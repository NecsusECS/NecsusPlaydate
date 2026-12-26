import import_playdate, std/bitops, std/importutils, vmath

const LCD_ROWSIZE* = 52'i32

type
  HEBitmapObj* = object
    data, mask: seq[uint8]
    rowbytes: int32
    boundsCoords, boundsSize, size: IVec2

  HEBitmap* = ref HEBitmapObj

  HEBitmaps* = ref seq[HEBitmap]

  AnyHEBitmap* = HEBitmap | HEBitmapObj

proc size*(he: AnyHEBitmap): IVec2 {.inline.} =
  he.size

proc isOpaque*(he: AnyHEBitmap): bool {.inline.} =
  ## True when the bitmap has no mask, meaning drawing it writes every pixel
  ## it covers
  he.mask.len == 0

proc bswap32*(n: uint32): uint32 {.importc: "__builtin_bswap32", nodecl, noSideEffect.}

proc shl32(n: uint32, s: uint32): uint32 {.inline.} =
  if s >= 32:
    0'u32
  else:
    n shl s

proc shr32(n: uint32, s: uint32): uint32 {.inline.} =
  (n shr (s and 31'u32)) * uint32(s < 32)

proc advance(p: ptr uint32, n: int32): ptr uint32 {.inline.} =
  cast[ptr uint32](cast[uint](p) + cast[uint](n * 4))

proc advanceU8(p: ptr uint8, n: int32): ptr uint8 {.inline.} =
  cast[ptr uint8](cast[int](p) + n.int)

proc safeByte(arr: openArray[uint8], idx: int32): uint8 {.inline.} =
  ## Reads a byte, treating any index past the end of `arr` as zero. Used for
  ## the one-byte lookahead needed to merge bit-shifted bytes near a row's edge.
  if idx < arr.len.int32:
    arr[idx]
  else:
    0'u8

proc combineWords(left, right, shiftMask: uint32): uint32 {.inline.} =
  (left and shiftMask) or (right and not shiftMask)

proc applyMask(frame, data, mask: uint32): uint32 {.inline.} =
  (frame and not mask) or (data and mask)

proc clipRight(frame, data: uint32, len: int32): uint32 {.inline.} =
  let clip = shl32(0xFFFFFFFF'u32, cast[uint32](32 - len))
  (data and clip) or (frame and not clip)

proc scanSetBits(b: uint8, xBase: int32, rowMinX, rowMaxX: var int32) {.inline.} =
  ## Updates the row's min/max set-column tracking from a single non-zero byte.
  rowMinX = min(rowMinX, xBase + countLeadingZeroBits(b).int32)
  rowMaxX = max(rowMaxX, xBase + 8 - countTrailingZeroBits(b).int32)

proc getBounds*(
    mask: openArray[uint8], rowbytes, width, height: int32
): tuple[coords, size: IVec2] =
  ## Scans byte-at-a-time (skipping all-zero bytes outright, and using bit-scan
  ## instructions to locate the first/last set bit within a non-zero byte)
  ## rather than testing every bit individually.
  var minX = width
  var minY = height
  var maxX: int32 = 0
  var maxY: int32 = 0
  let fullBytes = width div 8
  let tailBits = width mod 8
  let tailMask =
    if tailBits > 0:
      0xFF'u8 shl uint8(8 - tailBits)
    else:
      0'u8
  for y in 0 ..< height:
    let rowStart = y * rowbytes
    var rowMinX = width
    var rowMaxX: int32 = 0
    for byteIdx in 0 ..< fullBytes:
      let b = mask[rowStart + byteIdx]
      if b != 0:
        scanSetBits(b, byteIdx * 8, rowMinX, rowMaxX)
    if tailBits > 0:
      let b = mask[rowStart + fullBytes] and tailMask
      if b != 0:
        # tailMask already zeroes the low 8-tailBits bits, so the scanned
        # rowMaxX can never exceed width; no separate clamp is needed.
        scanSetBits(b, fullBytes * 8, rowMinX, rowMaxX)
    if rowMaxX > rowMinX:
      minX = min(minX, rowMinX)
      maxX = max(maxX, rowMaxX)
      minY = min(minY, y)
      maxY = y + 1
  if maxX == 0 and maxY == 0:
    return (ivec2(0, 0), ivec2(0, 0))
  return (ivec2(minX, minY), ivec2(maxX - minX, maxY - minY))

proc copyRowAligned(
    dst: var seq[uint8],
    dstRowStart: int32,
    src: openArray[uint8],
    srcByteBase: int32,
    fullBytes, tailBits: int32,
    tailMask: uint8,
) {.inline.} =
  ## Copies one row when `origin.x` is byte-aligned: a straight `copyMem` plus
  ## a masked partial tail byte.
  if fullBytes > 0:
    copyMem(addr dst[dstRowStart], unsafeAddr src[srcByteBase], fullBytes)
  if tailBits > 0:
    dst[dstRowStart + fullBytes] = src[srcByteBase + fullBytes] and tailMask

proc copyRowShifted(
    dst: var seq[uint8],
    dstRowStart: int32,
    src: openArray[uint8],
    srcByteBase: int32,
    fullBytes, tailBits: int32,
    shift, invShift, tailMask: uint8,
) {.inline.} =
  ## Copies one row when `origin.x` isn't byte-aligned: adjacent source bytes
  ## are merged with a sub-byte shift to produce each destination byte. Each
  ## source byte is read once and carried forward as `prevByte` rather than
  ## being re-read as both `lo` in one iteration and `hi` in the next. Only the
  ## very last lookahead of the row can run past the end of the whole source
  ## buffer (every earlier lookahead stays within this row), so `safeByte`'s
  ## bounds check is only needed there.
  if fullBytes == 0 and tailBits == 0:
    return
  var prevByte = src[srcByteBase]
  for byteIdx in 0 ..< fullBytes:
    let nextByte =
      if byteIdx == fullBytes - 1 and tailBits == 0:
        safeByte(src, srcByteBase + byteIdx + 1)
      else:
        src[srcByteBase + byteIdx + 1]
    dst[dstRowStart + byteIdx] = (prevByte shl shift) or (nextByte shr invShift)
    prevByte = nextByte
  if tailBits > 0:
    let lo = safeByte(src, srcByteBase + fullBytes + 1)
    dst[dstRowStart + fullBytes] =
      ((prevByte shl shift) or (lo shr invShift)) and tailMask

proc zeroPadRow(
    dst: var seq[uint8], dstRowStart, usedBytes, dstRowbytes: int32
) {.inline.} =
  for byteIdx in usedBytes ..< dstRowbytes:
    dst[dstRowStart + byteIdx] = 0'u8

proc bufferAlign8_32*(
    dst: var seq[uint8],
    dstRowbytes: int32,
    src: openArray[uint8],
    srcRowbytes: int32,
    origin, size: IVec2,
) =
  ## Copies byte-at-a-time rather than bit-at-a-time. When `origin.x` is
  ## byte-aligned each row is a straight `copyMem`; otherwise adjacent source
  ## bytes are merged with a sub-byte shift to produce each destination byte.
  let fullBytes = size.x div 8
  let tailBits = size.x mod 8
  let usedBytes = fullBytes + (if tailBits > 0: 1 else: 0)
  let shift = uint8(origin.x mod 8)
  let invShift = 8'u8 - shift
  let tailMask =
    if tailBits > 0:
      0xFF'u8 shl uint8(8 - tailBits)
    else:
      0'u8
  for dstY in 0 ..< size.y:
    let dstRowStart = dstY * dstRowbytes
    let srcRowStart = (origin.y + dstY) * srcRowbytes
    let srcByteBase = srcRowStart + origin.x div 8

    if shift == 0:
      copyRowAligned(dst, dstRowStart, src, srcByteBase, fullBytes, tailBits, tailMask)
    else:
      copyRowShifted(
        dst, dstRowStart, src, srcByteBase, fullBytes, tailBits, shift, invShift,
        tailMask,
      )

    zeroPadRow(dst, dstRowStart, usedBytes, dstRowbytes)

proc buildHEBitmap(
    result: HEBitmap,
    srcPixels: openArray[uint8],
    srcRowbytes: int32,
    maskPixels: openArray[uint8],
    maskRowbytes: int32,
    hasMask: bool,
) =
  if hasMask:
    let b = getBounds(maskPixels, maskRowbytes, result.size.x, result.size.y)
    result.boundsCoords = b.coords
    result.boundsSize = b.size
  else:
    result.boundsCoords = ivec2(0, 0)
    result.boundsSize = result.size
  result.rowbytes = ((result.boundsSize.x + 31) div 32) * 4
  let dataSize: int32 = result.rowbytes * result.boundsSize.y
  result.data = newSeq[uint8](dataSize)
  bufferAlign8_32(
    result.data, result.rowbytes, srcPixels, srcRowbytes, result.boundsCoords,
    result.boundsSize,
  )
  if hasMask:
    result.mask = newSeq[uint8](dataSize)
    bufferAlign8_32(
      result.mask, result.rowbytes, maskPixels, maskRowbytes, result.boundsCoords,
      result.boundsSize,
    )

proc newHEBitmap*(
    width, height: int32,
    srcPixels: openArray[uint8],
    srcRowbytes: int32,
    maskPixels: openArray[uint8],
    maskRowbytes: int32,
    hasMask: bool,
): HEBitmap =
  result = HEBitmap(size: ivec2(width, height))
  result.buildHEBitmap(srcPixels, srcRowbytes, maskPixels, maskRowbytes, hasMask)

proc blendWord(dst: var seq[uint8], offset: int32, word: uint32) {.inline.} =
  let target = cast[ptr uint32](addr dst[offset])
  target[] = target[] or bswap32(word)

proc blendShifted(dst: var seq[uint8], offset: int32, word, shift: uint32) {.inline.} =
  ## Writes a word `shift` pixels to the right of the one at `offset`
  dst.blendWord(offset, shr32(word, shift))
  # Only set when it has pixels in it, which also keeps it from passing the row's end
  let overflow = shl32(word, 32'u32 - shift)
  if overflow != 0:
    dst.blendWord(offset + 4, overflow)

proc copy*(src: HEBitmap, padding: int32 = 0): HEBitmap =
  ## Copies a bitmap, optionally adding `padding` transparent pixels on every side.
  ## The copy looks the same but is stored in full: it always has a mask, and its
  ## bounds aren't trimmed, so there is storage behind every pixel.
  assert(padding >= 0)
  let size = src.size + ivec2(padding * 2, padding * 2)
  let rowbytes = ((size.x + 31) div 32) * 4
  result = HEBitmap(
    size: size,
    boundsSize: size,
    rowbytes: rowbytes,
    data: newSeq[uint8](rowbytes * size.y),
    mask: newSeq[uint8](rowbytes * size.y),
  )

  let origin = src.boundsCoords + ivec2(padding, padding)
  let shift = cast[uint32](origin.x mod 32)

  for y in 0'i32 ..< src.boundsSize.y:
    let dstRow = (origin.y + y) * rowbytes + origin.x div 32 * 4
    for offset in countup(0'i32, src.rowbytes - 4, 4):
      let srcOffset = y * src.rowbytes + offset
      let inBounds =
        clipRight(0'u32, high(uint32), min(src.boundsSize.x - offset * 8, 32))
      let mask =
        if src.isOpaque:
          inBounds
        else:
          bswap32(cast[ptr uint32](addr src.mask[srcOffset])[]) and inBounds
      let data = bswap32(cast[ptr uint32](addr src.data[srcOffset])[]) and mask
      result.mask.blendShifted(dstRow + offset, mask, shift)
      result.data.blendShifted(dstRow + offset, data, shift)

proc fromLCDBitmap*(src: LCDBitmap): HEBitmap =
  privateAccess(PlaydateGraphics)
  privateAccess(BitmapDataObj)
  assert(not src.isNil, "fromLCDBitmap called with nil LCDBitmap")
  result = HEBitmap(size: ivec2(src.width.int32, src.height.int32))
  var bitmapData = src.getDataObj()
  # pdc trims image-table cells; the SDK then reports the full size but the
  # trimmed rowbytes, with no way to recover the trim offset or real height
  assert(
    bitmapData.rowbytes * 8 >= bitmapData.width,
    "fromLCDBitmap can't convert a trimmed image-table cell; prebuild a .hebs instead",
  )
  let srcLen = int32(bitmapData.rowbytes) * int32(bitmapData.height)
  let srcPtr = cast[ptr UncheckedArray[uint8]](bitmapData.data)
  let maskBmp = src.getBitmapMask()
  if not maskBmp.isNil:
    var maskData = maskBmp.getDataObj()
    let maskLen = int32(maskData.rowbytes) * int32(maskData.height)
    let maskPtr = cast[ptr UncheckedArray[uint8]](maskData.data)
    result.buildHEBitmap(
      srcPtr.toOpenArray(0, srcLen - 1),
      bitmapData.rowbytes.int32,
      maskPtr.toOpenArray(0, maskLen - 1),
      maskData.rowbytes.int32,
      true,
    )
  else:
    result.buildHEBitmap(
      srcPtr.toOpenArray(0, srcLen - 1), bitmapData.rowbytes.int32, [], 0'i32, false
    )

template writePixelWord(framePtr, data, len: untyped) =
  if len < 32:
    data = clipRight(bswap32(framePtr[]), data, len)
  framePtr[] = bswap32(data)
  framePtr = advance(framePtr, 1)
  len -= 32

template drawLoop(
    frameStartArg, dataStartArg, maskStartArg: untyped,
    hasMask: static bool,
    body: untyped,
) =
  var frameStart = frameStartArg
  var dataStart = dataStartArg
  var maskStart = maskStartArg
  for _ in y1 ..< y2:
    var framePtr {.inject.} = cast[ptr uint32](frameStart)
    var dataPtr {.inject.} = cast[ptr uint32](dataStart)
    var maskPtr {.inject.}: ptr uint32 =
      when hasMask:
        cast[ptr uint32](maskStart)
      else:
        nil
    body
    frameStart = advanceU8(frameStart, LCD_ROWSIZE)
    dataStart = advanceU8(dataStart, rowbytes)
    when hasMask:
      maskStart = advanceU8(maskStart, rowbytes)

proc drawRowsAligned(
    frameStartArg, dataStartArg, maskStartArg: ptr uint8,
    y1, y2, x1, x2: int32,
    rowbytes: int32,
    hasMask: static bool,
    inverted: static bool,
) =
  ## Fast path for x1 mod 32 == 0: source and destination words are already
  ## bit-aligned, so each full word is a straight copy (or direct mask-apply)
  ## with no bit-shifting/word-combining needed. Used heavily by full-screen,
  ## always-at-(0,0) draws like the level background.
  drawLoop(frameStartArg, dataStartArg, maskStartArg, hasMask):
    var len = x2 - x1 div 32 * 32

    while len > 0:
      var data = bswap32(dataPtr[])
      when inverted:
        data = not data

      when hasMask:
        let mask = bswap32(maskPtr[])
        data = applyMask(bswap32(framePtr[]), data, mask)
        maskPtr = advance(maskPtr, 1)

      dataPtr = advance(dataPtr, 1)
      writePixelWord(framePtr, data, len)

proc drawRowsRightShift(
    frameStartArg, dataStartArg, maskStartArg: ptr uint8,
    y1, y2, x1, x2: int32,
    shift, ogShiftMask: uint32,
    rowbytes: int32,
    hasMask: static bool,
    inverted: static bool,
) =
  drawLoop(frameStartArg, dataStartArg, maskStartArg, hasMask):
    var dataLeft = bswap32(framePtr[])
    var maskLeft = 0'u32
    var shiftMask = not shr32(0xFFFFFFFF'u32, cast[uint32](x1 mod 32))
    var len = x2 - x1 div 32 * 32

    while len > 0:
      var curData = bswap32(dataPtr[])
      when inverted:
        curData = not curData
      let dataRight = shr32(curData, shift)
      var data = combineWords(dataLeft, dataRight, shiftMask)

      when hasMask:
        let curMask = bswap32(maskPtr[])
        let maskRight = shr32(curMask, shift)
        let mask = combineWords(maskLeft, maskRight, shiftMask)
        data = applyMask(bswap32(framePtr[]), data, mask)

      dataLeft = shl32(curData, 32'u32 - shift)
      when hasMask:
        maskLeft = shl32(curMask, 32'u32 - shift)
        maskPtr = advance(maskPtr, 1)

      dataPtr = advance(dataPtr, 1)
      writePixelWord(framePtr, data, len)
      shiftMask = ogShiftMask

proc drawRowsLeftShift(
    frameStartArg, dataStartArg, maskStartArg: ptr uint8,
    y1, y2, x1, x2: int32,
    shift, shiftMaskBase: uint32,
    rowbytes: int32,
    hasMask: static bool,
    inverted: static bool,
) =
  drawLoop(frameStartArg, dataStartArg, maskStartArg, hasMask):
    var firstWord = bswap32(dataPtr[])
    when inverted:
      firstWord = not firstWord
    var dataLeft = shl32(firstWord, shift)
    var maskLeft =
      when hasMask:
        shl32(bswap32(maskPtr[]), shift)
      else:
        0'u32
    var clipLeftMask = not shr32(0xFFFFFFFF'u32, cast[uint32](x1 mod 32))
    var len = x2 - x1 div 32 * 32

    while len > 0:
      let fetchNext = (len + cast[int32](shift)) > 32
      var curData: uint32
      let dataRight: uint32 =
        if fetchNext:
          dataPtr = advance(dataPtr, 1)
          curData = bswap32(dataPtr[])
          when inverted:
            curData = not curData
          shr32(curData, 32'u32 - shift)
        else:
          curData = bswap32(dataPtr[])
          when inverted:
            curData = not curData
          bswap32(framePtr[])

      var data = combineWords(dataLeft, dataRight, shiftMaskBase)

      when hasMask:
        var curMask: uint32
        let maskRight: uint32 =
          if fetchNext:
            maskPtr = advance(maskPtr, 1)
            curMask = bswap32(maskPtr[])
            shr32(curMask, 32'u32 - shift)
          else:
            curMask = bswap32(maskPtr[])
            0'u32
        let mask = combineWords(maskLeft, maskRight, shiftMaskBase)
        data = applyMask(bswap32(framePtr[]), data, mask)

      if clipLeftMask != 0:
        data = (bswap32(framePtr[]) and clipLeftMask) or (data and not clipLeftMask)
        clipLeftMask = 0'u32

      dataLeft = shl32(curData, shift)
      when hasMask:
        maskLeft = shl32(curMask, shift)

      writePixelWord(framePtr, data, len)

proc draw*(bmp: HEBitmap, pos: IVec2, flipY: bool = false, inverted: bool = false) =
  ## Blits the bitmap at `pos`. When `inverted` is true the source pixels are
  ## colour-inverted (black<->white) while transparency is preserved untouched,
  ## producing a dark-on-light rendering for light-themed backgrounds.
  ## Bounds are trimmed to the opaque region, so a flipped bitmap mirrors the
  ## trimmed margins: the bottom margin becomes the top one.
  let drawPos =
    if flipY:
      ivec2(
        pos.x + bmp.boundsCoords.x,
        pos.y + bmp.size.y - bmp.boundsCoords.y - bmp.boundsSize.y,
      )
    else:
      pos + bmp.boundsCoords

  let x1 = max(drawPos.x, 0'i32)
  let y1 = max(drawPos.y, 0'i32)
  let x2 = min(drawPos.x + bmp.boundsSize.x, int32(LCD_COLUMNS))
  let y2 = min(drawPos.y + bmp.boundsSize.y, int32(LCD_ROWS))
  let offsetTop = y1 - drawPos.y

  if x1 >= x2 or y1 >= y2:
    return

  let framebuf = cast[ptr uint8](playdate.graphics.getFrame())

  let frameStart = advanceU8(framebuf, y1 * LCD_ROWSIZE + (x1 div 32) * 4)
  let hasMask = bmp.mask.len > 0

  let startRow =
    if flipY:
      bmp.boundsSize.y - 1 - offsetTop
    else:
      offsetTop
  let rowStep =
    if flipY:
      -bmp.rowbytes
    else:
      bmp.rowbytes

  template dispatch(inv: static bool) =
    if (x1 div 32 * 32) <= drawPos.x:
      let shift = cast[uint32](drawPos.x mod 32)
      let dataOffset = startRow * bmp.rowbytes
      let dataStart = cast[ptr uint8](addr bmp.data[dataOffset])
      if shift == 0:
        if hasMask:
          drawRowsAligned(
            frameStart,
            dataStart,
            cast[ptr uint8](addr bmp.mask[dataOffset]),
            y1,
            y2,
            x1,
            x2,
            rowStep,
            true,
            inv,
          )
        else:
          drawRowsAligned(
            frameStart, dataStart, nil, y1, y2, x1, x2, rowStep, false, inv
          )
      else:
        let ogShiftMask = not shr32(0xFFFFFFFF'u32, shift)
        if hasMask:
          drawRowsRightShift(
            frameStart,
            dataStart,
            cast[ptr uint8](addr bmp.mask[dataOffset]),
            y1,
            y2,
            x1,
            x2,
            shift,
            ogShiftMask,
            rowStep,
            true,
            inv,
          )
        else:
          drawRowsRightShift(
            frameStart, dataStart, nil, y1, y2, x1, x2, shift, ogShiftMask, rowStep,
            false, inv,
          )
    else:
      var shift = cast[uint32](abs(drawPos.x) mod 32)
      if drawPos.x >= 0 and shift > 0:
        shift = 32'u32 - shift
      let shiftMaskBase = shl32(0xFFFFFFFF'u32, shift)
      let offset32 = x1 div 32 * 32 - drawPos.x
      let dataOffset = startRow * bmp.rowbytes + (offset32 div 32) * 4
      let dataStart = cast[ptr uint8](addr bmp.data[dataOffset])
      if hasMask:
        drawRowsLeftShift(
          frameStart,
          dataStart,
          cast[ptr uint8](addr bmp.mask[dataOffset]),
          y1,
          y2,
          x1,
          x2,
          shift,
          shiftMaskBase,
          rowStep,
          true,
          inv,
        )
      else:
        drawRowsLeftShift(
          frameStart, dataStart, nil, y1, y2, x1, x2, shift, shiftMaskBase, rowStep,
          false, inv,
        )

  if inverted:
    dispatch(true)
  else:
    dispatch(false)

  playdate.graphics.markUpdatedRows(y1, y2 - 1)

const HEBitmapMagic = 0x48454249'i32 # "HEBI"
const HEBitmapHeaderSize = 40

proc toBytes*(bmp: HEBitmap): seq[byte] =
  let dataLen = int32(bmp.data.len)
  let maskLen = int32(bmp.mask.len)
  result = newSeq[byte](HEBitmapHeaderSize + dataLen + maskLen)
  var magic = HEBitmapMagic
  copyMem(addr result[0], addr magic, 4)
  copyMem(addr result[4], addr bmp.size.x, 4)
  copyMem(addr result[8], addr bmp.size.y, 4)
  copyMem(addr result[12], addr bmp.boundsCoords.x, 4)
  copyMem(addr result[16], addr bmp.boundsCoords.y, 4)
  copyMem(addr result[20], addr bmp.boundsSize.x, 4)
  copyMem(addr result[24], addr bmp.boundsSize.y, 4)
  copyMem(addr result[28], addr bmp.rowbytes, 4)
  copyMem(addr result[32], addr dataLen, 4)
  copyMem(addr result[36], addr maskLen, 4)
  if dataLen > 0:
    copyMem(addr result[HEBitmapHeaderSize], addr bmp.data[0], dataLen)
  if maskLen > 0:
    copyMem(addr result[HEBitmapHeaderSize + dataLen], addr bmp.mask[0], maskLen)

proc fromBytes*(
    result: var HEBitmapObj, bytes: openArray[byte]
) {.raises: [ValueError].} =
  if bytes.len < HEBitmapHeaderSize:
    raise newException(ValueError, "buffer too small for HEBitmap header")
  var magic, sizeX, sizeY, bcX, bcY, bsX, bsY, rowbytes, dataLen, maskLen: int32
  copyMem(addr magic, addr bytes[0], 4)
  copyMem(addr sizeX, addr bytes[4], 4)
  copyMem(addr sizeY, addr bytes[8], 4)
  copyMem(addr bcX, addr bytes[12], 4)
  copyMem(addr bcY, addr bytes[16], 4)
  copyMem(addr bsX, addr bytes[20], 4)
  copyMem(addr bsY, addr bytes[24], 4)
  copyMem(addr rowbytes, addr bytes[28], 4)
  copyMem(addr dataLen, addr bytes[32], 4)
  copyMem(addr maskLen, addr bytes[36], 4)
  if magic != HEBitmapMagic:
    raise newException(ValueError, "invalid HEBitmap magic")
  if dataLen < 0 or maskLen < 0:
    raise newException(ValueError, "invalid HEBitmap data lengths")
  if bytes.len < HEBitmapHeaderSize + dataLen + maskLen:
    raise newException(ValueError, "buffer too small for HEBitmap data")
  result.size = ivec2(sizeX, sizeY)
  result.boundsCoords = ivec2(bcX, bcY)
  result.boundsSize = ivec2(bsX, bsY)
  result.rowbytes = rowbytes
  result.data = newSeq[uint8](dataLen)
  if dataLen > 0:
    copyMem(addr result.data[0], addr bytes[HEBitmapHeaderSize], dataLen)
  result.mask = newSeq[uint8](maskLen)
  if maskLen > 0:
    copyMem(addr result.mask[0], addr bytes[HEBitmapHeaderSize + dataLen], maskLen)

const HEBitmapSeqMagic = 0x48454253'i32 # "HEBS"
const HEBitmapSeqHeaderSize = 8 # magic + count

proc toBytes*(bitmaps: ref seq[HEBitmap]): seq[byte] =
  let count = int32(bitmaps[].len)
  var chunks = newSeq[seq[byte]](count)
  var totalLen = HEBitmapSeqHeaderSize + count.int * 4
  for i in 0 ..< count:
    chunks[i] = bitmaps[i].toBytes()
    totalLen += chunks[i].len
  result = newSeq[byte](totalLen)
  var magic = HEBitmapSeqMagic
  copyMem(addr result[0], addr magic, 4)
  copyMem(addr result[4], addr count, 4)
  var pos = HEBitmapSeqHeaderSize
  for chunk in chunks:
    var chunkLen = int32(chunk.len)
    copyMem(addr result[pos], addr chunkLen, 4)
    pos += 4
    if chunkLen > 0:
      copyMem(addr result[pos], addr chunk[0], chunkLen)
      pos += chunkLen

proc fromBytes*(bytes: openArray[byte]): HEBitmap {.raises: [ValueError].} =
  result.new
  result[].fromBytes(bytes)

proc seqFromBytes*(bytes: openArray[byte]): HEBitmaps {.raises: [ValueError].} =
  if bytes.len < HEBitmapSeqHeaderSize:
    raise newException(ValueError, "buffer too small for HEBitmap seq header")
  var magic, count: int32
  copyMem(addr magic, addr bytes[0], 4)
  copyMem(addr count, addr bytes[4], 4)
  if magic != HEBitmapSeqMagic:
    raise newException(ValueError, "invalid HEBitmap seq magic")
  if count < 0:
    raise newException(ValueError, "invalid HEBitmap seq count")
  new(result)
  result[] = newSeq[HEBitmap](count)
  var pos = HEBitmapSeqHeaderSize
  for i in 0 ..< count:
    if pos + 4 > bytes.len:
      raise newException(ValueError, "buffer truncated reading HEBitmap seq entry")
    var chunkLen: int32
    copyMem(addr chunkLen, addr bytes[pos], 4)
    pos += 4
    if chunkLen < 0 or pos + chunkLen > bytes.len:
      raise newException(ValueError, "invalid HEBitmap seq entry length")
    result[i] = fromBytes(toOpenArray(bytes, pos, pos + chunkLen - 1))
    pos += chunkLen
