///|
fn main {
  let ts = @pyemd.generate_signal(
    "chirp_combo",
    sample_rate_hz=256.0,
    samples=512,
  ).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let cert = @pyemd.audit(res).unwrap()
  let hht = @pyemd.hilbert_huang_transform(res, n_freq_bins=48, n_time_bins=48).unwrap()
  let html = @pyemd.render_html_report(
    res,
    cert,
    hht,
    title="MoonBit PyEMD — Multi-Component Chirp Analysis",
  ).unwrap()
  println(html)
}
