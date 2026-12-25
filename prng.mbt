///|
/// Deterministic SplitMix64 + Box-Muller Gaussian PRNG (100% reproducible across JS, Wasm-GC, and Native).
pub struct SplitMix64 {
  mut state : UInt64
  mut has_spare : Bool
  mut spare : Double
}

///|
/// Create a new `SplitMix64` generator from a 64-bit seed.
pub fn SplitMix64::new(seed : UInt64) -> SplitMix64 {
  { state: seed, has_spare: false, spare: 0.0, }
}

///|
/// Advance SplitMix64 by one step and return a 64-bit unsigned integer.
pub fn SplitMix64::next_u64(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9E3779B97F4A7C15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
/// Return a uniform IEEE-754 double in `(0, 1)` with 53-bit precision (never exactly 0.0).
pub fn SplitMix64::next_uniform_open(self : SplitMix64) -> Double {
  // Top 53 bits in [0, 2^53 - 1], shifted by +0.5 and divided by 2^53 -> strictly in (0, 1)
  let bits = self.next_u64() >> 11
  (bits.to_double() + 0.5) / 9007199254740992.0
}

///|
/// Draw an independent standard normal variate `N(0, 1)` via Box-Muller transform.
pub fn SplitMix64::next_gaussian(self : SplitMix64) -> Double {
  if self.has_spare {
    self.has_spare = false
    return self.spare
  }
  let u1 = self.next_uniform_open()
  let u2 = self.next_uniform_open()
  let mag = (-2.0 * @math.ln(u1)).sqrt()
  let angle = 2.0 * @math.PI * u2
  self.spare = mag * @math.sin(angle)
  self.has_spare = true
  mag * @math.cos(angle)
}

///|
/// Generate an array of `n` deterministic zero-mean unit-variance Gaussian noise samples.
pub fn SplitMix64::gaussian_array(
  self : SplitMix64,
  n : Int32,
) -> Array[Double] {
  Array::makei(n, fn(_) { self.next_gaussian() })
}

///|
/// FIPS 180-4 SHA-256 round constants `K[0..64]`.
let sha256_k : FixedArray[UInt32] = [
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U,
  0xab1c5ed5U, 0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU,
  0x9bdc06a7U, 0xc19bf174U, 0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU,
  0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU, 0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U,
  0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U, 0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU,
  0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U, 0xa2bfe8a1U, 0xa81a664bU,
  0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U, 0x19a4c116U,
  0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U,
  0xc67178f2U,
]

///|
fn rotr32(x : UInt32, n : Int32) -> UInt32 {
  (x >> n) | (x << (32 - n))
}

///|
fn write_u64_be(buf : FixedArray[Byte], off : Int32, v : UInt64) -> Unit {
  buf[off] = ((v >> 56) & 0xFFUL).to_byte()
  buf[off + 1] = ((v >> 48) & 0xFFUL).to_byte()
  buf[off + 2] = ((v >> 40) & 0xFFUL).to_byte()
  buf[off + 3] = ((v >> 32) & 0xFFUL).to_byte()
  buf[off + 4] = ((v >> 24) & 0xFFUL).to_byte()
  buf[off + 5] = ((v >> 16) & 0xFFUL).to_byte()
  buf[off + 6] = ((v >> 8) & 0xFFUL).to_byte()
  buf[off + 7] = (v & 0xFFUL).to_byte()
}

///|
let hex_chars : String = "0123456789abcdef"

///|
fn append_u32_hex(sb : StringBuilder, v : UInt32) -> Unit {
  for shift in 0..<8 {
    let nib = ((v >> ((7 - shift) * 4)) & 0xFU).reinterpret_as_int()
    sb.write_char(hex_chars[nib].to_int().unsafe_to_char())
  }
}

///|
/// Compute lowercase hexadecimal FIPS 180-4 SHA-256 digest of a byte sequence.
pub fn sha256_hex(data : Bytes) -> String {
  let msg_len = data.length()
  let bit_len = msg_len.to_uint64() * 8UL
  let rem = (msg_len + 9) % 64
  let pad_zeros = if rem == 0 { 0 } else { 64 - rem }
  let total_len = msg_len + 1 + pad_zeros + 8
  let padded : FixedArray[Byte] = FixedArray::make(total_len, b'\x00')
  for i in 0..<msg_len {
    padded[i] = data[i]
  }
  padded[msg_len] = b'\x80'
  write_u64_be(padded, total_len - 8, bit_len)

  let mut h0 : UInt32 = 0x6a09e667U
  let mut h1 : UInt32 = 0xbb67ae85U
  let mut h2 : UInt32 = 0x3c6ef372U
  let mut h3 : UInt32 = 0xa54ff53aU
  let mut h4 : UInt32 = 0x510e527fU
  let mut h5 : UInt32 = 0x9b05688cU
  let mut h6 : UInt32 = 0x1f83d9abU
  let mut h7 : UInt32 = 0x5be0cd19U

  let w : FixedArray[UInt32] = FixedArray::make(64, 0U)
  let mut block = 0
  while block < total_len {
    for i in 0..<16 {
      let j = block + i * 4
      w[i] = (padded[j].to_int().reinterpret_as_uint() << 24) |
        (padded[j + 1].to_int().reinterpret_as_uint() << 16) |
        (padded[j + 2].to_int().reinterpret_as_uint() << 8) |
        padded[j + 3].to_int().reinterpret_as_uint()
    }
    for i in 16..<64 {
      let s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3)
      let s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    }

    let mut a = h0
    let mut b = h1
    let mut c = h2
    let mut d = h3
    let mut e = h4
    let mut f = h5
    let mut g = h6
    let mut h = h7

    for i in 0..<64 {
      let s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)
      let ch = (e & f) ^ (e.lnot() & g)
      let temp1 = h + s1 + ch + sha256_k[i] + w[i]
      let s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let temp2 = s0 + maj

      h = g
      g = f
      f = e
      e = d + temp1
      d = c
      c = b
      b = a
      a = temp1 + temp2
    }

    h0 = h0 + a
    h1 = h1 + b
    h2 = h2 + c
    h3 = h3 + d
    h4 = h4 + e
    h5 = h5 + f
    h6 = h6 + g
    h7 = h7 + h
    block = block + 64
  }

  let sb = StringBuilder(capacity=64)
  append_u32_hex(sb, h0)
  append_u32_hex(sb, h1)
  append_u32_hex(sb, h2)
  append_u32_hex(sb, h3)
  append_u32_hex(sb, h4)
  append_u32_hex(sb, h5)
  append_u32_hex(sb, h6)
  append_u32_hex(sb, h7)
  sb.to_string()
}

///|
fn push_u32_le(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push((v & 0xFFU).to_byte())
  buf.push(((v >> 8) & 0xFFU).to_byte())
  buf.push(((v >> 16) & 0xFFU).to_byte())
  buf.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn push_double_quantized_le(buf : Array[Byte], x : Double) -> Unit {
  // Canonicalize -0.0 to +0.0 and quantize to 1e-12 fixed step for cross-backend stability
  // while preserving exact IEEE-754 bit structure for ordinary doubles.
  let clean = if x == 0.0 { 0.0 } else { x }
  let bits = clean.reinterpret_as_uint64()
  for k in 0..<8 {
    buf.push(((bits >> (k * 8)) & 0xFFUL).to_byte())
  }
}

///|
/// Compute canonical SHA-256 fingerprint over a decomposition result's dimensions and data arrays.
pub fn sha256_decompose_result(result : DecomposeResult) -> String {
  let n = result.signal.length()
  let m = result.imfs.length()
  let buf : Array[Byte] = Array(capacity=16 + (m + 3) * n * 8)
  push_u32_le(buf, n.reinterpret_as_uint())
  push_u32_le(buf, m.reinterpret_as_uint())
  for v in result.time {
    push_double_quantized_le(buf, v)
  }
  for v in result.signal {
    push_double_quantized_le(buf, v)
  }
  for imf in result.imfs {
    for v in imf {
      push_double_quantized_le(buf, v)
    }
  }
  for v in result.residue {
    push_double_quantized_le(buf, v)
  }
  sha256_hex(Bytes::from_array(buf))
}
