///|
/// Convert a validated time-unit tag into seconds-per-unit multiplier.
/// Fail-closed: rejects unrecognized unit names.
pub fn time_unit_scale_seconds(unit_raw : String) -> Result[Double, PyEmdError] {
  let u = unit_raw.trim().to_lower()
  match u {
    "s" | "sec" | "secs" | "second" | "seconds" => Ok(1.0)
    "ms" | "msec" | "millisecond" | "milliseconds" => Ok(1.0e-3)
    "us" | "usec" | "microsecond" | "microseconds" => Ok(1.0e-6)
    "ns" | "nsec" | "nanosecond" | "nanoseconds" => Ok(1.0e-9)
    "min" | "mins" | "minute" | "minutes" => Ok(60.0)
    "sample" | "samples" => Ok(1.0)
    _ =>
      Err(
        InvalidConfig(
          "Unsupported TIME_UNIT \"" +
          unit_raw +
          "\"; expected s|ms|us|ns|min|sample",
        ),
      )
  }
}

///|
/// Normalize canonical unit tag string.
fn canonical_time_unit(unit_raw : String) -> Result[String, PyEmdError] {
  let u = unit_raw.trim().to_lower()
  match u {
    "s" | "sec" | "secs" | "second" | "seconds" => Ok("s")
    "ms" | "msec" | "millisecond" | "milliseconds" => Ok("ms")
    "us" | "usec" | "microsecond" | "microseconds" => Ok("us")
    "ns" | "nsec" | "nanosecond" | "nanoseconds" => Ok("ns")
    "min" | "mins" | "minute" | "minutes" => Ok("min")
    "sample" | "samples" => Ok("sample")
    _ =>
      Err(
        InvalidConfig(
          "Unsupported TIME_UNIT \"" +
          unit_raw +
          "\"; expected s|ms|us|ns|min|sample",
        ),
      )
  }
}

///|
/// Parse a finite IEEE-754 double strictly (supports Fortran `D`/`d` exponents, rejects `NaN`/`Inf`/junk).
fn parse_strict_double(
  token : String,
  line_no : Int32,
) -> Result[Double, PyEmdError] {
  let trimmed = token.trim().to_owned()
  if trimmed.is_empty() {
    return Err(ParseError(line_no, "Empty numeric field"))
  }
  let low = trimmed.to_lower()
  if low == "nan" ||
    low == "+nan" ||
    low == "-nan" ||
    low == "inf" ||
    low == "+inf" ||
    low == "-inf" ||
    low == "infinity" ||
    low == "+infinity" ||
    low == "-infinity" {
    return Err(
      ParseError(line_no, "Non-finite value \"" + trimmed + "\" is rejected"),
    )
  }
  // Support Fortran D-exponent notation (e.g. 1.25D-3 -> 1.25e-3)
  let normalized = if trimmed.contains("D") || trimmed.contains("d") {
    let sb = StringBuilder(capacity=trimmed.length())
    for ch in trimmed {
      if ch == 'D' || ch == 'd' {
        sb.write_char('e')
      } else {
        sb.write_char(ch)
      }
    }
    sb.to_string()
  } else {
    trimmed
  }
  let val = @string.parse_double(normalized) catch {
    _ =>
      return Err(
        ParseError(line_no, "Invalid floating-point token \"" + trimmed + "\""),
      )
  }
  if !is_finite_double(val) {
    return Err(
      ParseError(line_no, "Parsed non-finite value from \"" + trimmed + "\""),
    )
  }
  Ok(val)
}

///|
/// Split a CSV/TSV line by explicit delimiter `,` or `\t`, trimming spaces around fields.
fn split_delimited_line(line : String, delim : Char) -> Array[String] {
  let parts : Array[String] = []
  let sb = StringBuilder(capacity=line.length())
  for ch in line {
    if ch == delim {
      parts.push(sb.to_string().trim().to_owned())
      sb.reset()
    } else {
      sb.write_char(ch)
    }
  }
  parts.push(sb.to_string().trim().to_owned())
  parts
}

///|
fn is_header_cell(cell : String) -> Bool {
  let t = cell.trim().to_owned()
  if t.is_empty() {
    return false
  }
  let mut has_alpha = false
  for ch in t {
    if (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '_' {
      has_alpha = true
    }
  }
  if !has_alpha {
    return false
  }
  // Distinguish real headers ("time", "value_ms") from scientific numbers ("1e-3") or "NaN"/"Inf"
  let low = t.to_lower()
  if low == "nan" ||
    low == "+nan" ||
    low == "-nan" ||
    low == "inf" ||
    low == "+inf" ||
    low == "-inf" ||
    low == "infinity" {
    return false
  }
  let first = t[0].to_int().unsafe_to_char()
  (first >= 'a' && first <= 'z') ||
  (first >= 'A' && first <= 'Z') ||
  first == '_'
}

///|
/// Fail-closed parser for 1D time-series in CSV, TSV, or JSON format.
///
/// Features:
/// - Handles UTF-8 BOM (`\u{FEFF}`) and LF/CRLF/CR line endings.
/// - Rejects UTF-8 replacement characters (`\u{FFFD}`), `NaN`/`Inf`, non-monotonic time, and `< 4` samples.
/// - Parses semantic metadata directives `# TIME_UNIT: s|ms|us|ns|min|sample`, `# SAMPLE_RATE: <hz>`,
///   and `# LABEL: <text>` and fails closed on any unrecognized `# KEY: VALUE` semantic directive.
/// - Normalizes `TimeSeries.time` to seconds for exact physical time-unit invariance.
pub fn parse_timeseries(
  raw : String,
  default_sample_rate_hz~ : Double = 1.0,
) -> Result[TimeSeries, PyEmdError] {
  if !is_finite_double(default_sample_rate_hz) || default_sample_rate_hz <= 0.0 {
    return Err(InvalidConfig("default_sample_rate_hz must be finite and > 0"))
  }

  // Reject malformed UTF-8 replacement character
  for ch in raw {
    if ch == '\u{FFFD}' {
      return Err(
        ParseError(
          1, "Invalid UTF-8 replacement character (U+FFFD) detected in input",
        ),
      )
    }
  }

  // Strip optional UTF-8 BOM
  let content = if raw.has_prefix("\u{FEFF}") {
    raw.clamped_view(start=1).to_owned()
  } else {
    raw
  }

  let trimmed_all = content.trim().to_owned()
  if trimmed_all.is_empty() {
    return Err(ParseError(1, "Input time-series text is empty"))
  }

  // Route JSON object inputs directly to strict JSON parser
  if trimmed_all.has_prefix("{") {
    return parse_timeseries_json(trimmed_all, default_sample_rate_hz~)
  }

  // Split into lines preserving 1-based line numbers (handles CRLF, LF, CR)
  let lines : Array[String] = []
  let cur_sb = StringBuilder(capacity=128)
  let chars = content.to_array()
  let mut idx = 0
  while idx < chars.length() {
    let c = chars[idx]
    if c == '\r' {
      lines.push(cur_sb.to_string())
      cur_sb.reset()
      if idx + 1 < chars.length() && chars[idx + 1] == '\n' {
        idx = idx + 2
      } else {
        idx = idx + 1
      }
    } else if c == '\n' {
      lines.push(cur_sb.to_string())
      cur_sb.reset()
      idx = idx + 1
    } else {
      cur_sb.write_char(c)
      idx = idx + 1
    }
  }
  lines.push(cur_sb.to_string())

  let mut time_unit = "s"
  let mut time_scale = 1.0
  let mut sample_rate_hz = default_sample_rate_hz
  let mut has_explicit_sr = false
  let mut label = "timeseries"
  let mut delim : Char = ','
  let mut delim_chosen = false
  let mut col_count = 0
  let mut seen_data_or_header = false

  let raw_times : Array[Double] = []
  let values : Array[Double] = []

  for line_idx in 0..<lines.length() {
    let line_no = line_idx + 1
    let line = lines[line_idx].trim().to_owned()
    if line.is_empty() {
      continue
    }

    // Comment / semantic directive lines starting with '#'
    if line.has_prefix("#") {
      let body = line.clamped_view(start=1).trim().to_owned()
      match body.find(":") {
        None => continue
        Some(colon_pos) => {
          let key = body
            .clamped_view(start=0, end=colon_pos)
            .trim()
            .to_upper()
            .to_owned()
          let val = body.clamped_view(start=colon_pos + 1).trim().to_owned()
          match key {
            "TIME_UNIT" => {
              let cu = match canonical_time_unit(val) {
                Err(_) =>
                  return Err(
                    ParseError(
                      line_no,
                      "Invalid TIME_UNIT \"" +
                      val +
                      "\" (expected s|ms|us|ns|min|sample)",
                    ),
                  )
                Ok(u) => u
              }
              let sc = match time_unit_scale_seconds(cu) {
                Err(e) => return Err(e)
                Ok(s) => s
              }
              time_unit = cu
              time_scale = sc
            }
            "SAMPLE_RATE" => {
              let sr = match parse_strict_double(val, line_no) {
                Err(e) => return Err(e)
                Ok(v) => v
              }
              if sr <= 0.0 {
                return Err(ParseError(line_no, "SAMPLE_RATE must be > 0 Hz"))
              }
              sample_rate_hz = sr
              has_explicit_sr = true
            }
            "LABEL" => label = val
            _ =>
              return Err(
                ParseError(
                  line_no,
                  "Unsupported semantic directive \"" +
                  key +
                  "\" (supported: TIME_UNIT, SAMPLE_RATE, LABEL)",
                ),
              )
          }
        }
      }
      continue
    }

    if !delim_chosen {
      if line.contains("\t") && !line.contains(",") {
        delim = '\t'
      } else {
        delim = ','
      }
      delim_chosen = true
    }

    let cells = split_delimited_line(line, delim)
    if !seen_data_or_header {
      seen_data_or_header = true
      if cells.length() != 1 && cells.length() != 2 {
        return Err(
          ParseError(
            line_no,
            "Expected 1 (value) or 2 (time,value) columns, got " +
            cells.length().to_string(),
          ),
        )
      }
      // Check optional header row
      if is_header_cell(cells[0]) ||
        (cells.length() == 2 && is_header_cell(cells[1])) {
        col_count = cells.length()
        // Parse optional header time unit hints like "time_ms" or "time_us" fail-closed only if exact
        let h0 = cells[0].to_lower()
        if col_count == 2 {
          if h0 == "time_ms" || h0 == "t_ms" {
            time_unit = "ms"
            time_scale = 1.0e-3
          } else if h0 == "time_us" || h0 == "t_us" {
            time_unit = "us"
            time_scale = 1.0e-6
          } else if h0 == "time_min" || h0 == "t_min" {
            time_unit = "min"
            time_scale = 60.0
          }
        }
        continue
      }
      col_count = cells.length()
    } else if cells.length() != col_count {
      return Err(
        ParseError(
          line_no,
          "Column count mismatch: expected " +
          col_count.to_string() +
          ", got " +
          cells.length().to_string(),
        ),
      )
    }

    if col_count == 1 {
      let v = match parse_strict_double(cells[0], line_no) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      values.push(v)
    } else {
      let t_raw = match parse_strict_double(cells[0], line_no) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      let v = match parse_strict_double(cells[1], line_no) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      let t_sec = if time_unit == "sample" {
        t_raw / sample_rate_hz
      } else {
        t_raw * time_scale
      }
      if !raw_times.is_empty() {
        let prev = raw_times[raw_times.length() - 1]
        if t_sec <= prev {
          return Err(NonMonotonicTime(line_no, prev, t_sec))
        }
      }
      raw_times.push(t_sec)
      values.push(v)
    }
  }

  let n = values.length()
  if n == 0 {
    return Err(EmptySignal("No numeric samples parsed from input"))
  }
  if n < PYEMD_MIN_SAMPLES {
    return Err(InsufficientSamples(n, PYEMD_MIN_SAMPLES))
  }

  let final_times = if col_count == 1 {
    Array::makei(n, fn(i) { i.to_double() / sample_rate_hz })
  } else {
    raw_times
  }
  let effective_sr = if col_count == 1 || has_explicit_sr {
    sample_rate_hz
  } else {
    estimate_sample_rate(final_times)
  }

  Ok({
    time: final_times,
    values,
    time_unit,
    sample_rate_hz: effective_sr,
    label,
  })
}

///|
fn extract_json_number_array(
  arr : Array[Json],
  field : String,
) -> Result[Array[Double], PyEmdError] {
  let out : Array[Double] = Array(capacity=arr.length())
  for i in 0..<arr.length() {
    match arr[i] {
      Number(v, ..) => {
        if !is_finite_double(v) {
          return Err(NonFiniteValue(field, i + 1))
        }
        out.push(v)
      }
      _ =>
        return Err(
          ParseError(
            1,
            "JSON field \"" +
            field +
            "\" element " +
            (i + 1).to_string() +
            " is not a number",
          ),
        )
    }
  }
  Ok(out)
}

///|
/// Fail-closed JSON time-series parser.
/// Accepted keys: `"values"`, `"time"`, `"time_unit"`, `"sample_rate_hz"`, `"label"`.
/// Rejects unknown keys to prevent silently ignoring semantic unit/scaling metadata.
pub fn parse_timeseries_json(
  raw : String,
  default_sample_rate_hz~ : Double = 1.0,
) -> Result[TimeSeries, PyEmdError] {
  let parsed = @json.parse(raw) catch {
    e => return Err(ParseError(1, "Invalid JSON time-series: " + e.to_string()))
  }
  let obj = match parsed {
    Object(m) => m
    _ => return Err(ParseError(1, "JSON time-series root must be an object"))
  }

  // Fail-closed key whitelist check
  for k, _ in obj {
    if k != "values" &&
      k != "time" &&
      k != "time_unit" &&
      k != "sample_rate_hz" &&
      k != "label" {
      return Err(
        ParseError(
          1,
          "Unsupported semantic JSON field \"" +
          k +
          "\" (allowed: values, time, time_unit, sample_rate_hz, label)",
        ),
      )
    }
  }

  let values = match obj.get("values") {
    Some(Array(arr)) =>
      match extract_json_number_array(arr, "values") {
        Err(e) => return Err(e)
        Ok(xs) => xs
      }
    Some(_) =>
      return Err(ParseError(1, "JSON field \"values\" must be an array"))
    None =>
      return Err(ParseError(1, "JSON time-series missing required \"values\""))
  }

  let n = values.length()
  if n == 0 {
    return Err(EmptySignal("JSON \"values\" array is empty"))
  }
  if n < PYEMD_MIN_SAMPLES {
    return Err(InsufficientSamples(n, PYEMD_MIN_SAMPLES))
  }

  let time_unit = match obj.get("time_unit") {
    None => "s"
    Some(String(u)) =>
      match canonical_time_unit(u) {
        Err(e) => return Err(e)
        Ok(cu) => cu
      }
    Some(_) =>
      return Err(ParseError(1, "JSON field \"time_unit\" must be a string"))
  }
  let time_scale = match time_unit_scale_seconds(time_unit) {
    Err(e) => return Err(e)
    Ok(sc) => sc
  }

  let mut sample_rate_hz = default_sample_rate_hz
  let mut has_sr = false
  match obj.get("sample_rate_hz") {
    None => ()
    Some(Number(v, ..)) => {
      if !is_finite_double(v) || v <= 0.0 {
        return Err(
          ParseError(1, "JSON field \"sample_rate_hz\" must be finite and > 0"),
        )
      }
      sample_rate_hz = v
      has_sr = true
    }
    Some(_) =>
      return Err(
        ParseError(1, "JSON field \"sample_rate_hz\" must be a number"),
      )
  }

  let label = match obj.get("label") {
    None => "timeseries"
    Some(String(s)) => s
    Some(_) =>
      return Err(ParseError(1, "JSON field \"label\" must be a string"))
  }

  let times = match obj.get("time") {
    None => Array::makei(n, fn(i) { i.to_double() / sample_rate_hz })
    Some(Array(arr)) => {
      let raw_t = match extract_json_number_array(arr, "time") {
        Err(e) => return Err(e)
        Ok(xs) => xs
      }
      if raw_t.length() != n {
        return Err(LengthMismatch(raw_t.length(), n))
      }
      let scaled = Array::makei(n, fn(i) {
        if time_unit == "sample" {
          raw_t[i] / sample_rate_hz
        } else {
          raw_t[i] * time_scale
        }
      })
      for i in 1..<n {
        if scaled[i] <= scaled[i - 1] {
          return Err(NonMonotonicTime(i + 1, scaled[i - 1], scaled[i]))
        }
      }
      scaled
    }
    Some(_) => return Err(ParseError(1, "JSON field \"time\" must be an array"))
  }

  let eff_sr = if has_sr { sample_rate_hz } else { estimate_sample_rate(times) }
  Ok({ time: times, values, time_unit, sample_rate_hz: eff_sr, label, })
}

///|
/// Serialize a `TimeSeries` into canonical two-column CSV with explicit `# TIME_UNIT` and `# LABEL` headers.
pub fn format_timeseries_csv(
  ts : TimeSeries,
  output_unit~ : String = "s",
) -> Result[String, PyEmdError] {
  let cu = match canonical_time_unit(output_unit) {
    Err(e) => return Err(e)
    Ok(u) => u
  }
  let sc = match time_unit_scale_seconds(cu) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let n = ts.values.length()
  if ts.time.length() != n {
    return Err(LengthMismatch(ts.time.length(), n))
  }
  let sb = StringBuilder(capacity=n * 32 + 64)
  sb.write_string("# LABEL: ")
  sb.write_string(ts.label)
  sb.write_string("\n# TIME_UNIT: ")
  sb.write_string(cu)
  sb.write_string("\ntime,value\n")
  for i in 0..<n {
    let t_out = if cu == "sample" {
      ts.time[i] * ts.sample_rate_hz
    } else {
      ts.time[i] / sc
    }
    sb.write_string(t_out.to_string())
    sb.write_char(',')
    sb.write_string(ts.values[i].to_string())
    sb.write_char('\n')
  }
  Ok(sb.to_string())
}

///|
/// Parse a serialized `DecomposeResult` JSON snapshot (supports both bare `DecomposeResult`
/// and CLI envelope `{"ok": true, "result": { ... }}`).
pub fn parse_decompose_snapshot_json(
  raw : String,
) -> Result[DecomposeResult, PyEmdError] {
  let parsed = @json.parse(raw) catch {
    e =>
      return Err(
        ParseError(1, "Invalid decomposition JSON snapshot: " + e.to_string()),
      )
  }
  let root_obj = match parsed {
    Object(m) => m
    _ =>
      return Err(ParseError(1, "Decomposition snapshot must be a JSON object"))
  }
  let obj = match root_obj.get("result") {
    Some(Object(inner)) => inner
    _ => root_obj
  }

  let algorithm : DecomposeMethod = match obj.get("algorithm") {
    Some(String("Emd")) | Some(String("emd")) => Emd
    Some(String("Eemd")) | Some(String("eemd")) => Eemd
    Some(String("Ceemdan")) | Some(String("ceemdan")) => Ceemdan
    Some(other) =>
      return Err(
        ParseError(
          1,
          "Unsupported decomposition algorithm in snapshot: " +
          other.stringify(),
        ),
      )
    None => return Err(ParseError(1, "Snapshot missing \"algorithm\" field"))
  }

  let time = match obj.get("time") {
    Some(Array(a)) =>
      match extract_json_number_array(a, "time") {
        Err(e) => return Err(e)
        Ok(xs) => xs
      }
    _ => return Err(ParseError(1, "Snapshot missing numeric array \"time\""))
  }
  let signal = match obj.get("signal") {
    Some(Array(a)) =>
      match extract_json_number_array(a, "signal") {
        Err(e) => return Err(e)
        Ok(xs) => xs
      }
    _ => return Err(ParseError(1, "Snapshot missing numeric array \"signal\""))
  }
  let residue = match obj.get("residue") {
    Some(Array(a)) =>
      match extract_json_number_array(a, "residue") {
        Err(e) => return Err(e)
        Ok(xs) => xs
      }
    _ => return Err(ParseError(1, "Snapshot missing numeric array \"residue\""))
  }
  let imfs : Array[Array[Double]] = []
  match obj.get("imfs") {
    Some(Array(rows)) =>
      for r in 0..<rows.length() {
        match rows[r] {
          Array(cols) =>
            match
              extract_json_number_array(cols, "imfs[" + r.to_string() + "]") {
              Err(e) => return Err(e)
              Ok(xs) => imfs.push(xs)
            }
          _ =>
            return Err(
              ParseError(1, "Snapshot \"imfs\" entry must be a number array"),
            )
        }
      }
    _ => return Err(ParseError(1, "Snapshot missing array \"imfs\""))
  }
  let sift_iterations : Array[Int32] = []
  match obj.get("sift_iterations") {
    Some(Array(arr)) =>
      for elem in arr {
        match elem {
          Number(v, ..) => sift_iterations.push(v.to_int())
          _ =>
            return Err(
              ParseError(1, "Snapshot \"sift_iterations\" must contain numbers"),
            )
        }
      }
    _ => ()
  }
  let config_summary = match obj.get("config_summary") {
    Some(String(s)) => s
    _ => ""
  }

  Ok({
    algorithm,
    time,
    signal,
    imfs,
    residue,
    sift_iterations,
    config_summary,
  })
}
