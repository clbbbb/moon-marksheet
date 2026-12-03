///|
fn read_calibration_case(
  template : @marks.Template,
  manifest : String,
  entry : Json,
) -> @marks.CalibrationCase raise @marks.MarkError {
  guard entry is Object(fields) &&
    fields.get("image") is Some(String(image)) &&
    fields.get("truth") is Some(String(truth)) else {
    raise @marks.Invalid("calibration entry needs image and truth paths")
  }
  let actual = @marks.scan(read_image(locate(manifest, image)), template)
  let expected = @marks.truth_from_json(read_json(locate(manifest, truth)))
  @marks.CalibrationCase::new(actual, expected)
}

///|
fn print_calibration(
  template : @marks.Template,
  manifest : String,
  policies : String,
) -> Unit raise @marks.MarkError {
  guard read_json(manifest) is Object(layout) &&
    layout.get("version") == Some(Json::number(1.0)) &&
    layout.get("cases") is Some(Array(entries)) else {
    raise @marks.Invalid("expected version 1 calibration manifest with cases")
  }
  guard read_json(policies) is Array(candidates) else {
    raise @marks.Invalid("policy file must contain a JSON array of candidates")
  }
  if entries.is_empty() ||
    entries.length() > 1000 ||
    candidates.is_empty() ||
    candidates.length() > 100 {
    raise @marks.Invalid(
      "calibration needs 1 to 1000 images and 1 to 100 policies",
    )
  }
  let options : Array[@marks.DetectionPolicy] = []
  for candidate in candidates {
    options.push(@marks.DetectionPolicy::from_json(candidate))
  }
  let cases : Array[@marks.CalibrationCase] = []
  for entry in entries {
    cases.push(read_calibration_case(template, manifest, entry))
  }
  let results = @marks.calibrate(cases, options)
  println(Json::array(results.map(result => result.json())).stringify())
}
