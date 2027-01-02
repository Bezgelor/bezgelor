defmodule BezgelorWorld.Challenges.DisarmingFingersTest.Field do
  @moduledoc false
  use BezgelorWorld.Script

  # The challenge's dead soldier (the binding names it) and a patch of Hungering Fingers.
  @impl true
  def on_add_to_map(%{type: :player}, ctx),
    do: [{:spawn, args(ctx), {1.0, 0.0, 0.0}}, {:spawn, 39_873, {8.0, 0.0, 0.0}}]

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.DisarmingFingersTest do
  @moduledoc """
  "Disarming Fingers" (challenges 689 and 1088, Southern Grimvault): "Toss Dead Striketeam Soldier limbs into Hungering
  Fingers before time runs out". Using a dead soldier puts a limb in the player's hand ("Limb in Hand", Spell4 41755, 30 s),
  and the throw (Limb Toss, 41747, the challenge's ability) takes it away (`BezgelorWorld.Quest.TagAuras`, #4326).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Quest.TagAuras

  # The challenge => its dead soldier.
  @soldiers %{689 => 39_905, 1088 => 58_405}
  @fingers 39_873
  @limb 41_755
  @toss 41_747

  @moduletag timeout: 120_000

  defp limb?(zone, guid), do: Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == @limb))

  defp placed(zone, creature_id) do
    assert eventually(fn -> creatures_of(zone, creature_id, {0.0, 0.0, 0.0}) != [] end, 3_000)
    hd(creatures_of(zone, creature_id, {0.0, 0.0, 0.0})).entity.guid
  end

  for {challenge, soldier} <- @soldiers do
    test "a dead soldier of #{challenge} gives a limb, and the throw at the fingers takes it and counts" do
      challenge = unquote(challenge)
      soldier = unquote(soldier)
      zone = start_zone(scripts: [{:map, :all, __MODULE__.Field, soldier}])

      guid =
        enter(zone, connection(),
          id: 79_000 + System.unique_integer([:positive]),
          health: 100_000,
          character: [level: 50, world_zone_id: Challenge.info(challenge).restriction_zone]
        )

      body = placed(zone, soldier)
      refute limb?(zone, guid)
      Instance.activate_unit(zone, guid, body, :cast, 1)
      assert eventually(fn -> limb?(zone, guid) end, 6_000), "no limb from creature #{soldier}"

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @toss,
        target_id: placed(zone, @fingers),
        client_cast_id: 2,
        ground_position: {8.0, 0.0, 0.0},
        confirm_cast: true
      })

      assert eventually(
               fn ->
                 match?(%{count: 1}, activity(zone, {:player_challenges, guid}).challenges.active[challenge])
               end,
               6_000
             ),
             "the throw did not count"

      assert eventually(fn -> not limb?(zone, guid) end, 3_000), "the limb stayed in the hand"
      assert script_errors(zone) == []
    end
  end

  test "only these two units give a challenge's tag, each to who runs its own challenge" do
    running = for c <- Store.list(:challenges), do: c.id

    givers =
      for c <- Store.list(:creatures_full),
          id = Map.get(c, :ID) || Map.get(c, :id),
          [_ | _] = spells <- [TagAuras.for_challenge(id, running)],
          into: %{},
          do: {id, spells}

    assert givers == %{39_905 => [@limb], 58_405 => [@limb]}
    assert TagAuras.for_challenge(39_905, [1088]) == []
    assert TagAuras.for_challenge(39_905, []) == []
    assert TagAuras.for_challenge(39_905, MapSet.new([689])) == [@limb]
  end
end
