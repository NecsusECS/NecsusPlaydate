type RingBuffer*[N: static int, T] = object
  ## Single stack based ring buffer
  values: array[N, T]
  len, next: int32

proc add*[N, T](buffer: var RingBuffer[N, T], value: T) =
  ## Adds a value, replacing the oldest one when the buffer is full
  buffer.values[buffer.next] = value
  buffer.next = (buffer.next + 1) mod N.int32
  buffer.len = min(buffer.len + 1, N.int32)

proc contains*[N, T](buffer: RingBuffer[N, T], value: T): bool =
  ## Whether a value is still in the buffer
  for i in 0 ..< buffer.len:
    if buffer.values[i] == value:
      return true
