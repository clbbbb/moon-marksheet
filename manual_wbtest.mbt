///|
test "explicit corners retain layout validation and survive journal restore" {
  let (template, image) = test_sheet()
  let corners = template_markers()
  let scanned = scan_corners(image, template, corners)
  assert_true(scanned.registration.manual)
  assert_eq(scanned.pending(), [1, 4])
  let sheet = Sheet::new("manual", scanned)
  sheet.review(1, Choose([3][:]), "Manual corner registration", 0)
  corners[0] = point(0, 0)
  assert_eq(scanned.registration.corners[0], point(51, 51))
  let journal = parse_json(sheet.journal().stringify())
  let restored = resume_sheet(image, template, journal)
  assert_true(restored.scan.registration.manual)
  assert_eq(restored.pending(), [4])
  assert_eq(restored.outcome(1), Responded([3][:]))
  let mismatch = try {
    ignore(replay_journal(scan(image, template), journal))
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(mismatch)
  for
    changed in [
      [],
      [point(0, 0), point(839, 0), point(839, 1187), point(0, 1187)],
      [point(-50, 51), point(788, 51), point(788, 1136), point(51, 1136)],
      [point(51, 51), point(788, 1136), point(788, 51), point(51, 1136)],
    ] {
    let rejected = try {
      ignore(scan_corners(image, template, changed))
      false
    } catch {
      RegistrationFailed(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}
