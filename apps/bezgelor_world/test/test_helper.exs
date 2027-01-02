# Client-data and third-party tests skip themselves when their files are absent
# (BezgelorData.DataDir); only the :no_client_data tests then run.
{client_exclude, client_include} = BezgelorData.DataDir.test_tags()

# Client-oracle tests need the local WildStar client; see BezgelorProtocol.ClientOracle.
oracle_exclude = if BezgelorProtocol.ClientOracle.available?(), do: [], else: [:client_oracle]

# The day-one run (test/e2e/day_one_test.exs) plays characters for tens of
# minutes: only with `--include day_one`.
oracle_exclude = [:day_one, :audit, :sweep, :slow | oracle_exclude]

# Quest logs, experience and currency of players in zone instances are kept in
# memory (no database in these tests).
Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.MemoryStore)
Application.put_env(:bezgelor_world, :path_store, BezgelorWorld.Path.MemoryStore)
Application.put_env(:bezgelor_world, :duel_store, BezgelorWorld.Duel.MemoryStore)
Application.put_env(:bezgelor_world, :world_boss_store, BezgelorWorld.WorldBoss.MemoryStore)
Application.put_env(:bezgelor_world, :progress_store, BezgelorWorld.Progress.MemoryStore)
Application.put_env(:bezgelor_world, :ability_store, :memory)
# The store's tests are written against the designed catalog (fixed ids, prices and kinds);
# the retail catalog has its own test (storefront/retail_catalog_test.exs).
Application.put_env(:bezgelor_world, :storefront_catalog, :designed)

# The combat soak test (50 players, 500 creatures for minutes) runs on demand:
# `mix test test/combat/soak_test.exs --include soak` (SOAK_SECONDS sets its length).
# Spell effects land after their Spell4Effects delayTime (Kick: 166 ms).
# The encounter simulator's published runs (real-time boss fights): `--include encounter_sim`.
# A release loads every module at boot; a test run loads each at its first call, one at a time
# through the code server. A zone whose load met a module no test had called yet waited there
# behind other loads, and its first call timed out at 10 s (a stuck zone's stack:
# Zone.Instance.handle_continue -> :error_handler.undefined_function -> :code_server.call).
# Load the umbrella's modules first, as a release does.
umbrella_apps = [
  :bezgelor_core,
  :bezgelor_crypto,
  :bezgelor_protocol,
  :bezgelor_db,
  :bezgelor_data,
  :bezgelor_world
]

for app <- umbrella_apps,
    modules = Application.spec(app, :modules),
    is_list(modules),
    do: Code.ensure_all_loaded(modules)

# The table of the spells that use a unit is read at a player's first hit. The server builds it at its start
# (`BezgelorWorld.Warmup`). Built in a test's zone, it takes about a second from the test that hits first.
BezgelorWorld.Spell.AuraEffects.activate_spells()

# No ore wurm comes up from a gathered node unless a test asks for one (BezgelorWorld.Zone.OreWurms,
# a 1 % roll): a gathering test would now and then find its ore replaced by a wurm.
BezgelorWorld.Zone.OreWurms.put_roll(1.0)

# No dug-in ore or relic node digs itself out and runs unless a test asks for it
# (BezgelorWorld.Zone.Creatures.scurry_draw/0, a 2 % roll).
BezgelorWorld.Zone.Creatures.put_scurry_roll(100.0)

# No gathered relic node wakes up as an active node, and no active node sends out a probe, unless a
# test asks (BezgelorWorld.Zone.ActiveRelicNodes, 7 % and 15 % rolls).
BezgelorWorld.Zone.ActiveRelicNodes.put_roll(100.0)
BezgelorWorld.Zone.ActiveRelicNodes.put_probe_roll(100.0)

BezgelorDb.DataCase.start_exunit(
  exclude: client_exclude ++ oracle_exclude ++ [:soak, :encounter_sim],
  include: client_include,
  assert_receive_timeout: 1_000
)
