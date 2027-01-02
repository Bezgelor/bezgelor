defmodule BezgelorWorld.Script.EnrageAfterWipeTest.Director do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  # everyone in the zone dies: a wipe
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  # a map script that changes a boss's damage (the Chieftain's army level, War of the Wilds)
  def on_signal(:scale, {guid, scale}, _ctx), do: [{:set_damage_scale, guid, scale}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.EnrageAfterWipeTest do
  @moduledoc """
  A boss's enrage raises its damage scale for that fight. When the group wipes, the next pull meets the boss as it was
  before the first one (`{:set_damage_scale, who, :at_rest}`, `Script.Encounter`).

  Played in a zone: a boss enrages, kills the group, goes home and is pulled again, and the hits of its own swings are
  read from the player's health. The scales come from the bosses' data, never from this file.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.EnrageAfterWipeTest.Director
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.BayOfBetrayal.Calidor

  @bev 61_463
  @slimy 61_468
  @selene 28_735
  @selene_vet 28_736
  @arsenax 17_928
  @calidor 67_701

  @sturdy 100_000_000
  @boss_at {0.0, 0.0, 0.0}
  # in front of him (yaw 0 faces -z), in reach of a melee swing
  @player_at {0.0, 0.0, -2.0}
  # damage dealt: physical, tech, magic
  @multipliers [141, 142, 143]
  @no_luck %{102 => 0.0, 154 => 0.0}

  # -- the bosses ----------------------------------------------------------------------------------------------------

  defp script_of(creature_id) do
    Enum.find(Registry.lookup(:creature, creature_id), fn {_module, spec} -> match?(%{phases: _}, spec) end) ||
      flunk("no encounter is bound to #{creature_id}")
  end

  # Every binding whose enrage changes the boss's own damage scale, by creature.
  defp enraging do
    for %{type: :creature, id: id, args: %{enrage: %{actions: actions}}} <- Registry.all(), enrage_scale(actions), uniq: true, do: id
  end

  defp enrage_scale(actions), do: Enum.find_value(actions, fn a -> with {:set_damage_scale, :self, x} when is_number(x) <- a, do: x, else: (_ -> nil) end)

  # What an enrage multiplies the boss's damage by, from its own data.
  defp times(spec, difficulty) do
    tuned = get_in(spec, [Access.key(:tuning), difficulty]) || %{}
    enrage_scale(spec.enrage.actions) / (Map.get(tuned, :damage_scale) || 1.0)
  end

  # -- a fight ---------------------------------------------------------------------------------------------------------

  # The boss with its enrage, its phases and its swings, without its abilities: what hurts the player is a swing.
  defp zone_with(creature_id, difficulty, opts \\ []) do
    {module, spec} = script_of(creature_id)
    spec = %{spec | abilities: [], stationary: true}
    spec = if opts[:swings] == false, do: %{spec | auto_attack: false}, else: spec
    spec = Keyword.get(opts, :spec, & &1).(spec)

    zone =
      start_zone(
        scripts: [{:map, :all, Director, nil}, {:creature, [creature_id], module, spec}],
        instance: %{kind: :dungeon, owner: nil, difficulty: difficulty, defeated: []}
      )

    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @boss_at, 50}})
    guid = eventually(fn -> with [c | _] <- creatures_of(zone, creature_id, @boss_at, 5.0), do: c.entity.guid, else: (_ -> nil) end, 3_000)
    assert guid, "#{creature_id} did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    # no critical hits and no Multi-Hits: a swing's hits differ by their spread alone (95-103%)
    :ok = Instance.update_creature(zone, guid, &put_properties(&1, @no_luck))
    {zone, guid, spec}
  end

  defp put_properties(c, properties), do: %{c | entity: Map.put(c.entity, :properties, Map.merge(Map.get(c.entity, :properties) || %{}, properties))}

  defp join(zone, id) do
    player = enter(zone, connection(), id: id, position: @player_at, health: @sturdy, luck: false, character: [level: 50])
    heal(zone, player)
    player
  end

  defp heal(zone, player), do: :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})

  defp pull(zone, guid, player) do
    assert eventually(fn -> match?({:ok, :damaged, _}, damage(zone, guid, player, 1)) end, 5_000), "he cannot be hurt"
    assert eventually(fn -> state_of(zone, guid).phase != nil end, 3_000), "the fight did not begin"
  end

  defp script_on(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid))

  defp state_of(zone, guid) do
    {:ok, state} = Instance.scripts(zone, {:state, script_on(zone, guid).id})
    state
  end

  defp call(zone, guid, hook, args), do: Instance.scripts(zone, {:trigger, script_on(zone, guid).id, hook, args})
  defp enrage(zone, guid), do: call(zone, guid, :on_timer, [:enrage, nil])

  # The group dies; he goes home, is healed, and waits.
  defp wipe(zone, guid) do
    Instance.scripts(zone, {:signal_maps, :hurt, {@sturdy * 2, guid}})
    assert eventually(fn -> state_of(zone, guid).phase == nil end, 10_000), "the wipe did not reset the encounter"

    assert eventually(
             fn ->
               c = Instance.get_creature(zone, guid)
               c.ai.state not in [:combat, :evade] and c.entity.health == c.entity.max_health
             end,
             10_000
           ),
           "he did not go home healed"
  end

  defp multipliers(zone, guid) do
    properties = Map.get(Instance.get_creature(zone, guid).entity, :properties) || %{}
    Map.take(properties, @multipliers)
  end

  # The next hit the player takes.
  defp next_hit(zone, player) do
    heal(zone, player)

    eventually(
      fn ->
        {:ok, e} = Instance.get_entity(zone, player)
        if e.health < @sturdy, do: @sturdy - e.health
      end,
      15_000
    ) || flunk("no swing hit the player: #{inspect(script_errors(zone), limit: 3)}")
  end

  # Pull, a hit, the enrage, a hit, the wipe, pull again, a hit: `{first, enraged, again}`.
  defp hits(zone, guid) do
    first_group = join(zone, 7_701)
    pull(zone, guid, first_group)
    first = next_hit(zone, first_group)
    enrage(zone, guid)
    enraged = next_hit(zone, first_group)
    wipe(zone, guid)

    second_group = join(zone, 7_702)
    pull(zone, guid, second_group)
    {first, enraged, next_hit(zone, second_group)}
  end

  # -- the next hit ------------------------------------------------------------------------------------------------------

  for {who, creature_id, difficulty} <- [
        {"Bev-O-Rage (Ultimate Protogames)", @bev, 0},
        {"Selene (Sanctuary of the Swordmaiden)", @selene, 0},
        {"Selene, veteran", @selene_vet, 1},
        {"Slimy Feast, whose module has its own on_evade", @slimy, 0},
        {"Arsenax Severus (Hycrest Insurrection), the plain encounter runner", @arsenax, 0}
      ] do
    test "#{who}: after an enrage and a wipe the next pull's hits are normal again" do
      # (Slimy Feast's food and Selene's darkness are not swings: they stay away)
      quiet = fn spec ->
        if is_map(spec.extra) and is_map(spec.extra["food"]),
          do: put_in(spec.extra["food"], Map.merge(spec.extra["food"], %{"first_ms" => 600_000, "drop_every_ms" => [600_000]})),
          else: spec
      end

      {zone, guid, spec} = zone_with(unquote(creature_id), unquote(difficulty), spec: quiet)
      expected = times(spec, if(unquote(difficulty) == 0, do: "normal", else: "veteran"))
      assert expected > 1.2

      {first, enraged, again} = hits(zone, guid)
      assert_in_delta enraged / first, expected, expected * 0.12, "the enrage: #{first} then #{enraged}"
      assert_in_delta again / first, 1.0, 0.12, "after the wipe: #{first} then #{again} (enraged #{enraged})"
    end
  end

  # -- every boss --------------------------------------------------------------------------------------------------------

  test "the bosses whose enrage raises their damage" do
    assert length(enraging()) >= 19
  end

  for difficulty <- [0, 1], part <- 0..3 do
    test "every enraging boss is itself again after a wipe (difficulty #{difficulty}, part #{part + 1} of 4)" do
      for {creature_id, i} <- Enum.with_index(Enum.sort(enraging())), rem(i, 4) == unquote(part) do
        {zone, guid, spec} = zone_with(creature_id, unquote(difficulty), swings: false)
        before = multipliers(zone, guid)
        max_health = Instance.get_creature(zone, guid).entity.max_health

        pull(zone, guid, join(zone, 7_701))
        enrage(zone, guid)
        assert multipliers(zone, guid) != before, "#{spec.name} (#{creature_id}): the enrage changed nothing"

        wipe(zone, guid)
        assert multipliers(zone, guid) == before, "#{spec.name} (#{creature_id}): #{inspect(before)} before, #{inspect(multipliers(zone, guid))} after"
        assert Instance.get_creature(zone, guid).entity.max_health == max_health, "#{spec.name} (#{creature_id}): his health"
      end
    end
  end

  # -- what is his own stays --------------------------------------------------------------------------------------------------

  describe "what the wipe takes back is the fight's alone" do
    test "two wipes in a row, and an enrage in the second fight too" do
      {zone, guid, _spec} = zone_with(@bev, 0, swings: false)
      before = multipliers(zone, guid)

      for id <- [7_701, 7_702] do
        pull(zone, guid, join(zone, id))
        enrage(zone, guid)
        enrage(zone, guid)
        assert multipliers(zone, guid) != before
        wipe(zone, guid)
        assert multipliers(zone, guid) == before
      end
    end

    test "multipliers he had from elsewhere before the pull (a helper with its boss's) come back, not his tuning's" do
      {zone, guid, _spec} = zone_with(@bev, 0, swings: false)
      own = %{141 => 0.37, 142 => 0.41, 143 => 0.43}
      :ok = Instance.update_creature(zone, guid, &put_properties(&1, own))
      pull(zone, guid, join(zone, 7_701))
      enrage(zone, guid)
      assert multipliers(zone, guid) != own
      wipe(zone, guid)
      assert multipliers(zone, guid) == own
    end

    test "a scale the map script gives him in the fight (the Chieftain's army level) stays" do
      {zone, guid, _spec} = zone_with(@bev, 0, swings: false)
      pull(zone, guid, join(zone, 7_701))
      enrage(zone, guid)
      enraged = multipliers(zone, guid)
      Instance.scripts(zone, {:signal_maps, :scale, {guid, 0.5}})
      assert eventually(fn -> multipliers(zone, guid) != enraged end, 3_000)
      given = multipliers(zone, guid)
      wipe(zone, guid)
      assert multipliers(zone, guid) == given
    end

    test "Calidor, stronger for the rival teams killed before the pull, is as strong after a wipe" do
      {zone, guid, _spec} = zone_with(@calidor, 0, swings: false)
      assert {Calidor, _} = script_of(@calidor)
      tuned = multipliers(zone, guid)
      call(zone, guid, :on_signal, ["stronger", %{teams: 2}])
      stronger = multipliers(zone, guid)
      assert stronger != tuned
      pull(zone, guid, join(zone, 7_701))
      wipe(zone, guid)
      assert multipliers(zone, guid) == stronger
    end

    test "killed while enraged: his body has his normal damage again, for a next life" do
      {zone, guid, spec} = zone_with(@arsenax, 0, swings: false)
      assert {Encounter, _} = script_of(@arsenax)
      before = multipliers(zone, guid)
      player = join(zone, 7_701)
      pull(zone, guid, player)
      enrage(zone, guid)
      assert multipliers(zone, guid) != before
      {:ok, :killed, _} = damage(zone, guid, player, Instance.get_creature(zone, guid).entity.health + 1)
      assert eventually(fn -> multipliers(zone, guid) == before end, 3_000), "#{spec.name} kept his enrage"
    end
  end
end
