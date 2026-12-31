import std/unittest, necsuspd/util/ringbuffer

suite "Ring buffer":
  test "An empty buffer contains nothing, not even the default value":
    var buffer: RingBuffer[3, int32]
    check(0'i32 notin buffer)

  test "Contains every value added until it is full":
    var buffer: RingBuffer[3, int32]
    buffer.add(1)
    check(1'i32 in buffer)
    check(0'i32 notin buffer)
    buffer.add(2)
    buffer.add(3)
    for value in 1'i32 .. 3'i32:
      check(value in buffer)

  test "Replaces the oldest value once full":
    var buffer: RingBuffer[3, int32]
    for value in 1'i32 .. 7'i32:
      buffer.add(value)
    for value in 1'i32 .. 4'i32:
      check(value notin buffer)
    for value in 5'i32 .. 7'i32:
      check(value in buffer)
