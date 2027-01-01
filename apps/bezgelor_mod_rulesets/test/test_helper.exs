# The names of items and titles and the starting gear come from the extracted client tables (BezgelorData.DataDir);
# without them only the tests of the pure rules run.
{client_exclude, client_include} = BezgelorData.DataDir.test_tags()
BezgelorDb.DataCase.start_exunit(exclude: client_exclude, include: client_include)
