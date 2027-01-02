defmodule BezgelorWorld.RaidAttackCase do
  @moduledoc """
  One attack of a raid's encounter at a time, at the encounter's full strength: `fight/2` puts its creature in an empty zone
  with a player before it, `use_ability/4` fires the attack, `losses/3` lists what it costs. `lands?/3` asks one row of a spell.
  """
  import BezgelorWorld.ScriptCase
  import ExUnit.Assertions

  alias BezgelorData.Store
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.Instance

  defmodule Place do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, position}, _ctx), do: [{:spawn, creature_id, position, tag: creature_id, level: 50, faction: 691}]
    def on_signal(:cast, {who, spell4_id, target}, _ctx), do: [{:cast, who, spell4_id, target}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  @sturdy 100_000_000
  @tether 20

  @doc "The health of `fight/2`'s player: more than any hit takes."
  def sturdy, do: @sturdy

  # `creature_id` alone in an empty zone with its raid's script, a player before it. Its timers are held and it does not swing:
  # the one attack a test fires is all that hurts.
  def fight(creature_id, opts \\ []) do
    b = Enum.find(Registry.all(), &(&1.type == :creature and &1.id == creature_id))
    for {_difficulty, t} <- b.args.tuning, do: assert(t.damage_scale == 1.0, "not at full strength")

    zone =
      start_zone(
        world_id: Keyword.get(opts, :world_id, 960_000 + System.unique_integer([:positive])),
        instance_id: 720_000 + System.unique_integer([:positive]),
        instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: []},
        scripts: [{:map, :all, __MODULE__.Place, nil}, {:creature, [creature_id], b.module, %{b.args | auto_attack: false}}]
      )

    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, {0.0, 0.0, 0.0}}})
    enemy = eventually(fn -> with [c | _] <- creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 30.0), do: c.entity.guid, else: (_ -> nil) end, 3_000)
    assert enemy, "it did not come: #{inspect(script_errors(zone), limit: 3)}"
    :ok = Instance.update_creature(zone, enemy, &(&1 |> Map.put(:auto_attack, false) |> Map.put(:script_flags, Map.put(Map.get(&1, :script_flags) || %{}, :stationary, true))))
    player = enter(zone, connection(), position: Keyword.get(opts, :at, {0.0, 0.0, 8.0}), character: [level: 50], luck: false)
    # (more than any hit takes: `losses/3` puts it back after each)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})
    join_fight(zone, enemy, [player])
    assert eventually(fn -> sstate(zone, enemy).phase == 1 end, 2_000)
    hold_timers(zone, script_id(zone, enemy))
    {zone, enemy, player, b.args}
  end

  def script_id(zone, owner), do: Enum.find_value(script_list(zone), &if(&1.owner == owner, do: &1.id))

  def sstate(zone, owner) do
    {:ok, s} = Instance.scripts(zone, {:state, script_id(zone, owner)})
    s
  end

  def use_ability(zone, enemy, args, spell4_id) do
    ability = Enum.find(args.abilities, &(&1.spell4_id == spell4_id))
    assert ability, "#{spell4_id} is not in its list"
    Instance.scripts(zone, {:trigger, script_id(zone, enemy), :on_timer, [{:ability, ability.index}, nil]})
  end

  def health(zone, guid), do: zone |> Instance.get_entity(guid) |> elem(1) |> Map.get(:health)
  def heal(zone, guid), do: :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy})

  # What `guid` loses in `ms`, hit by hit: its health is put back after each, so no number of them kills.
  def losses(zone, guid, ms), do: losses(zone, guid, System.monotonic_time(:millisecond) + ms, [])

  defp losses(zone, guid, until, lost) when is_integer(until) do
    now = health(zone, guid)
    lost = if now < @sturdy, do: [@sturdy - now | lost], else: lost
    if now < @sturdy, do: heal(zone, guid)

    if System.monotonic_time(:millisecond) < until do
      Process.sleep(100)
      losses(zone, guid, until, lost)
    else
      Enum.reverse(lost)
    end
  end

  def auras({world, instance}, guid), do: Map.values(Map.get(zone_state({world, instance}).player_info[guid], :auras) || %{})
  def zone_state({world, instance}), do: GenServer.call(Instance.via_tuple(world, instance), :get_state, 10_000)
  @doc "The Tether that holds `guid`, or nil."
  def held(zone, guid), do: Enum.find(auras(zone, guid), &(&1[:cc_state] == @tether))

  # A unit as a cast has it, for the rows of a spell taken one by one.
  defp unit(attrs) do
    Map.merge(
      %{
        position: {0.0, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        level: 50,
        health: 1_000_000_000,
        max_health: 10_000,
        shield: 0,
        max_shield: 0,
        properties: %{35 => 1_000.0},
        alive?: true,
        abilities: [],
        action_set: [],
        vitals: %{},
        auras: [],
        class: nil
      },
      attrs
    )
  end

  def creature(id), do: unit(%{guid: 0x4000_0001, type: :creature, entity_type: 0, creature_id: id, faction: 1209})

  def target(attrs),
    do: unit(Map.merge(%{guid: 0x2000_0001, type: :player, entity_type: 20, position: {0.0, 0.0, 5.0}, faction: 167, properties: %{}}, attrs))

  # Does Spell4Effects row `row_id` do anything to `target`? (No deflect.)
  def lands?(row_id, caster, target) do
    {:ok, row} = Store.get(:spell4_effects, row_id)
    {:ok, spell4} = Store.get(:spells, row.spellId)
    acc = {[%{flags: row.targetFlags, unit: target, effects: []}], [], []}
    units = [caster, target]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _low, high -> high - 1 end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    Caster.run_effect(row, spell4, caster, acc, world) != acc
  end
end
