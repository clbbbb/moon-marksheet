///|
fn read_calibration_case(
  template : @marks.Template,
  manifest : String,
  entry : Json,
) -> @marks.CalibrationCase? raise @marks.MarkError {
  guard entry is Object(fields) &&
    fields.get("image") is Some(String(image)) &&
    fields.get("truth") is Some(String(truth)) else {
    raise @marks.Invalid("calibration entry needs image and truth paths")
  }
  let source = read_image(locate(manifest, image))
  let expected = @marks.truth_from_json(read_json(locate(manifest, truth)))
  let actual = @marks.scan(source, template) catch {
    @marks.RegistrationFailed(_) => return None
    error => raise error
  }
  Some(@marks.CalibrationCase::new(actual, expected))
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
    if read_calibration_case(template, manifest, entry) is Some(example) {
      cases.push(example)
    }
  }
  let reports = if cases.is_empty() {
    options.map(policy => {
      Map([
        ("policy", policy.json()),
        ("total", Json::number(0.0)),
        ("deferred", Json::number(0.0)),
        ("automatic_errors", Json::number(0.0)),
        ("missed_marks", Json::number(0.0)),
        ("false_marks", Json::number(0.0)),
        ("automatic_error_rate", Json::null()),
        ("review_rate", Json::null()),
      ])
    })
  } else {
    @marks.calibrate(cases, options).map(result => {
      guard result.json() is Object(fields) else {
        abort("expected calibration object")
      }
      fields
    })
  }
  let failed = entries.length() - cases.length()
  for report in reports {
    report["sheets"] = Json::number(entries.length().to_double())
    report["registration_failures"] = Json::number(failed.to_double())
    report["registration_failure_rate"] = Json::number(
      failed.to_double() / entries.length().to_double(),
    )
  }
  println(Json::array(reports.map(Json::object)).stringify())
}
