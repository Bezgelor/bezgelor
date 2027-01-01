# The achievement categories come from the extracted client tables (BezgelorData.DataDir); without them these
# tests are skipped.
{client_exclude, client_include} = BezgelorData.DataDir.test_tags()
BezgelorDb.DataCase.start_exunit(exclude: client_exclude, include: client_include)
