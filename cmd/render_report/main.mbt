///|
fn run() -> Result[String, @pyemd.PyEmdError] {
  let ts = match
    @pyemd.generate_signal("chirp_combo", sample_rate_hz=256.0, samples=512) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let res = match @pyemd.emd(ts.values, time=Some(ts.time)) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let cert = match @pyemd.audit(res) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let hht = match
    @pyemd.hilbert_huang_transform(res, n_freq_bins=48, n_time_bins=48) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  @pyemd.render_html_report(
    res,
    cert,
    hht,
    title="MoonBit PyEMD — Multi-Component Chirp Analysis",
  )
}

///|
fn main {
  match run() {
    Ok(html) => println(html)
    Err(e) => {
      let err_out : Json = {
        "ok": ToJson::to_json(false),
        "error": ToJson::to_json(e),
      }
      println(err_out.stringify())
    }
  }
}
