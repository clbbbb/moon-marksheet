///|
fn open_review(
  template : @marks.Template,
  image_path : String,
  journal_path : String,
) -> @marks.Sheet raise @marks.MarkError {
  @marks.resume_sheet(read_image(image_path), template, read_json(journal_path))
}

///|
fn load_batch(
  template : @marks.Template,
  manifest_path : String,
) -> @marks.Batch raise @marks.MarkError {
  guard read_json(manifest_path) is Object(manifest) &&
    manifest.get("version") == Some(Json::number(1.0)) &&
    manifest.get("sheets") is Some(Array(entries)) else {
    raise @marks.Invalid("expected a version 1 batch manifest with sheets")
  }
  if entries.is_empty() || entries.length() > 1000 {
    raise @marks.Invalid("batch manifest must list 1 to 1000 sheets")
  }
  let batch = @marks.Batch::new(template)
  for entry in entries {
    guard entry is Object(row) &&
      row.get("id") is Some(String(id)) &&
      row.get("image") is Some(String(child)) else {
      raise @marks.Invalid("batch entry needs string id and image fields")
    }
    let path = locate(manifest_path, child)
    let sheet = match row.get("journal") {
      Some(String(journal)) =>
        open_review(template, path, locate(manifest_path, journal))
      Some(Null) | None =>
        @marks.Sheet::new(id, @marks.scan(read_image(path), template))
      _ => raise @marks.Invalid("batch journal must be a path or null")
    }
    if sheet.id != id {
      raise @marks.Invalid("journal sheet ID differs from the batch entry")
    }
    batch.add(sheet)
  }
  batch
}

///|
fn print_grades(
  template : @marks.Template,
  manifest : String,
  key_path : String,
  format : String,
) -> Unit raise @marks.MarkError {
  let batch = load_batch(template, manifest)
  let key = @marks.AnswerKey::from_json(template, read_json(key_path))
  let grades = key.batch_grades(batch)
  match format {
    "csv" => print(@marks.grades_csv(grades))
    "json" =>
      println(Json::array(grades.map(grade => grade.json())).stringify())
    _ => raise @marks.Invalid("grade format must be csv or json")
  }
}
