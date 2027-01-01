# The runes come from the extracted client tables (BezgelorData.DataDir); without them these tests are skipped.
{client_exclude, client_include} = BezgelorData.DataDir.test_tags()
ExUnit.start(exclude: client_exclude, include: client_include)
