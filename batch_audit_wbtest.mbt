///|
test "batch audit tracks automatic evidence and final results independently" {
  let template = Template::uniform("Audit matrix", 2, 3, 1)
  let first = render_fixture(template, [Ink::solid(0, 0)], serial=Some(10))
  let second = render_fixture(
    template,
    [Ink::solid(0, 1), Ink::solid(0, 2), Ink::solid(1, 0)],
    serial=Some(11),
  )
  let third = render_fixture(
    template,
    [
      { question: 0, option: 1, darkness: 60, radius: 7, dx: 0, dy: 0, },
      Ink::solid(1, 2),
    ],
    serial=Some(12),
  )
  let a = Sheet::new("A", scan(first, template))
  let b = Sheet::new("B", scan(second, template))
  let c = Sheet::new("C", scan(third, template))
  let batch = Batch::new(template)
  batch.add(b)
  batch.add(c)
  batch.add(a)
  assert_eq(batch.ids(), ["A", "B", "C"])
  let before = batch.audit()
  assert_eq(before[0].machine["accepted"], 1)
  assert_eq(before[0].machine["too_many"], 1)
  assert_eq(before[0].machine["ambiguous"], 1)
  assert_eq(before[0].final_states["pending"], 2)
  assert_eq(before[0].option_counts.to_owned(), [1, 0, 0])
  assert_eq(before[1].option_counts.to_owned(), [1, 0, 1])
  assert_eq(before[1].final_states["blank"], 1)
  a.review(0, Choose([0][:]), "Confirmed without change", 0)
  b.review(0, Reject, "Two marks", 0)
  c.review(0, Choose([1][:]), "Shallow mark", 0)
  let after = batch.audit()
  assert_eq(after[0].machine, before[0].machine)
  assert_eq(after[0].manual, 3)
  assert_eq(after[0].changed, 2)
  assert_eq(after[0].final_states["invalid"], 1)
  assert_eq(after[0].final_states["answered"], 2)
  assert_eq(after[0].option_counts.to_owned(), [1, 1, 0])
  assert_eq(after[0].final_states["pending"], 0)
  let report = batch.audit_json()
  assert_true(report.stringify().contains("\"too_many\":1"))
  assert_true(
    batch.audit_csv().contains("1,3,1,0,1,1,0,0,2,0,1,3,2,1,1,0,,,,,"),
  )
}

///|
test "evidence remains addressable for all sixty questions and eight options" {
  let template = Template::uniform("Full page", 60, 8, 1)
  let inks : Array[Ink] = []
  for question in 0..<60 {
    if question % 4 != 0 {
      inks.push(Ink::solid(question, question % 8))
    }
  }
  let original = render_fixture(template, inks)
  let detected = scan(original, template)
  assert_eq(detected.readings.length(), 60)
  assert_eq(detected.printed_serial, None)
  assert_eq(detected.pending(), [])
  let sheet = Sheet::new("capacity-test", detected)
  for index in 0..<60 {
    let expected = if index % 4 == 0 {
      NoResponse
    } else {
      Responded([index % 8][:])
    }
    assert_eq(sheet.outcome(index), expected)
  }
  let final_bubble = template.bubble(59, 7)
  let blank_option = detected.crop(original, 59, 7)
  let evidence = detected.crop(original, 59, 59 % 8)
  assert_true(final_bubble.y < SERIAL_Y.to_double())
  assert_true(
    blank_option.pixel(blank_option.width / 2, blank_option.height / 2) > 200,
  )
  assert_true(evidence.pixel(evidence.width / 2, evidence.height / 2) < 50)
}

///|
test "combined evaluation preserves denominators even with no automatic results" {
  let template = Template::uniform("All deferred", 1, 2, 1)
  let image = render_fixture(template, [
    { question: 0, option: 1, darkness: 60, radius: 7, dx: 0, dy: 0, },
  ])
  let scan = scan(image, template)
  let sheet = Sheet::new("deferred", scan)
  let pending = evaluate(sheet, [[1]])
  assert_eq(pending.auto_questions, 0)
  let summary = pending.json()
  assert_true(summary.stringify().contains("\"auto_error_rate\":null"))
  sheet.review(0, Choose([1][:]), "Matched source", 0)
  let corrected = evaluate(sheet, [[1]])
  let total = Evaluation::empty().combine(pending).combine(corrected)
  assert_eq(total.questions, 2)
  assert_eq(total.auto_errors, 0)
  assert_eq(total.review_questions, 2)
  assert_eq(total.reviewed_correct, 1)
  assert_eq(total.unresolved, 1)
}
