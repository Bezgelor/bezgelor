# Health checks query the database; tests tagged :database run when PostgreSQL answers.
{client_exclude, client_include} = BezgelorData.DataDir.test_tags()
# (whole fights in real time run on demand: `--include encounter_sim`)
BezgelorDb.DataCase.start_exunit(exclude: client_exclude ++ [:encounter_sim], include: client_include)
