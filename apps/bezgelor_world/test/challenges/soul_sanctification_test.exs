defmodule BezgelorWorld.Challenges.SoulSanctificationTest do
  @moduledoc """
  GitHub #3988 (report 4369): Soul Sanctification (challenge 977, Wilderrun) had no spirits to purify.
  `BezgelorWorld.Scripts.SoulSanctification` sends them down to the Everpool.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{Challenge, Script}
  alias BezgelorWorld.Scripts.SoulSanctification

  @moduletag timeout: 120_000

  @challenge 977
  @purifier 45_867
  @tainted [47_180, 47_234]
  @purified [47_235, 48_045]
  # The Everpool Approach, and where the reporter stood.
  @approach 1446
  @reporter {2084.1, -738.7, -3193.2}
  # Some of the places the spirits were seen at (x, z).
  @seen [
    {2138, -3184},
    {2117, -3194},
    {2104, -3197},
    {2097, -3210},
    {2077, -3154},
    {2093, -3173},
    {2085, -3189},
    {2081, -3213},
    {2098, -3152},
    {2084, -3165},
    {2078, -3176},
    {2090, -3205}
  ]

  setup do
    {:ok,
     zone:
       start_zone(
         instance_id: 41_000 + System.unique_integer([:positive]),
         scripts: [{:map, :all, SoulSanctification, nil}]
       )}
  end

  defp join(zone) do
    guid =
      enter(zone, connection(),
        id: 79_000 + System.unique_integer([:positive]),
        position: @reporter,
        health: 100_000,
        character: [level: 39, faction_id: 166, world_zone_id: @approach]
      )

    _ = Instance.info(zone)
    guid
  end

  defp start(zone, guid) do
    assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok
    assert activity(zone, {:challenge, guid, :activate, @challenge, 1}) == :ok
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@challenge] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp spirit(zone, kinds) do
    Enum.find_value(kinds, fn kind -> zone |> creatures_of(kind, @reporter) |> List.first() end)
  end

  defp purify(zone, guid, target, cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @purifier,
      target_id: target,
      client_cast_id: cast_id
    })
  end

  defp hidden?(zone, guid, unit) do
    state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    unit in Map.get(state.player_info[guid], :script_hidden, MapSet.new())
  end

  test "the spirits walk the client's three ways, past the places they were seen at" do
    legs = Enum.flat_map(SoulSanctification.ways(), &Enum.chunk_every(SoulSanctification.walked(&1), 2, 1, :discard))

    for {x, z} <- @seen do
      near =
        for [{x1, _, z1}, {x2, _, z2}] <- legs, k <- 0..10 do
          :math.sqrt((x1 + (x2 - x1) * k / 10 - x) ** 2 + (z1 + (z2 - z1) * k / 10 - z) ** 2)
        end

      assert Enum.min(near) < 4.0, "nothing walks past #{x}, #{z}"
    end

    assert Enum.sort(SoulSanctification.spirits()) == Enum.sort(@tainted ++ @purified)
    assert Enum.any?(Script.Registry.lookup(:map, 22), &(elem(&1, 0) == SoulSanctification))
  end

  test "no spirit walks while nobody runs the challenge", %{zone: zone} do
    _guid = join(zone)
    refute eventually(fn -> spirit(zone, @tainted ++ @purified) end, SoulSanctification.every_ms() + 1_500)
  end

  test "purifying a tainted spirit counts and takes it away; a purified one does not count", %{zone: zone} do
    guid = join(zone)
    start(zone, guid)

    tainted = eventually(fn -> spirit(zone, @tainted) end, 10_000)
    assert tainted, "no tainted spirit came"
    purified = eventually(fn -> spirit(zone, @purified) end, 10_000)
    assert purified, "no purified spirit came"

    # It is on its way to the pool.
    {_, _, from} = tainted.entity.position
    unit = tainted.entity.guid

    assert eventually(fn -> walked?(zone, @tainted, unit, from) end, 6_000), "the spirit stands still"

    purify(zone, guid, purified.entity.guid, 7)
    collect_packets_for(2_500)
    assert count(zone, guid) == 0
    assert alive?(zone, @purified, purified.entity.guid), "the wrong spirit went"

    purify(zone, guid, unit, 8)
    assert eventually(fn -> count(zone, guid) == 1 end, 4_000), "the tainted spirit did not count"
    assert eventually(fn -> not alive?(zone, @tainted, unit) end, 4_000), "the purified spirit stayed"
    assert script_errors(zone) == []
  end

  test "only who runs the challenge sees the spirits", %{zone: zone} do
    runner = join(zone)
    other = join(zone)
    start(zone, runner)

    spirit = eventually(fn -> spirit(zone, @tainted) end, 10_000)
    assert spirit, "no tainted spirit came"
    unit = spirit.entity.guid
    assert eventually(fn -> hidden?(zone, other, unit) end, 1_000)
    refute hidden?(zone, runner, unit)

    # Who begins while it walks sees it from then on.
    start(zone, other)
    assert eventually(fn -> not hidden?(zone, other, unit) end, SoulSanctification.every_ms() + 1_500)
  end

  test "the Purifier counts on the spirits its own spell advances the challenge for" do
    {s, _} = Challenge.activate(%Challenge{}, @challenge, 0, %{force: true})

    for hit <- [[], @purified] do
      {s, _} = Challenge.event(s, {:cast, @purifier}, 1, %{hit: hit})
      assert s.active[@challenge].count == 0
    end

    for kind <- @tainted do
      {s, _} = Challenge.event(s, {:cast, @purifier}, 1, %{hit: [kind]})
      assert s.active[@challenge].count == 1
    end
  end

  defp alive?(zone, kinds, unit),
    do: Enum.any?(kinds, fn kind -> Enum.any?(creatures_of(zone, kind, @reporter), &(&1.entity.guid == unit)) end)

  defp walked?(zone, kinds, unit, from) do
    Enum.any?(kinds, fn kind ->
      Enum.any?(creatures_of(zone, kind, @reporter), fn c ->
        {_, _, z} = BezgelorWorld.Zone.CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
        c.entity.guid == unit and abs(z - from) > 2.0
      end)
    end)
  end
end
