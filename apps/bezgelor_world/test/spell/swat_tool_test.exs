defmodule BezgelorWorld.Spell.SwatToolTest do
  @moduledoc """
  One execution of a Soldier SWAT mission's tool: when its hit is told to the mission (`:path_tool_hit`,
  `BezgelorWorld.Path.SwatTools`). The missions themselves: `BezgelorWorld.Zone.SwatToolsTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Path.SwatTools
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @at {100.0, 0.0, 100.0}
  @soldier 0x2000_0001
  @foe 0x4000_0001

  # Rows of crowd control alone, with a missile (mission 896)
  @destabilizer 29_949
  # Two direct Damage rows (mission 1720)
  @chain_gun 34_694
  # The cone of the extinguisher and what it casts at each plant (mission 1711)
  @extinguisher 34_673
  @doused 34_716
  # A Proc row (mission 1723)
  @lightning_shield 51_752

  defp soldier do
    %{
      guid: @soldier,
      type: :player,
      entity_type: 20,
      position: @at,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 20,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 20) |> Map.merge(%{35 => 100.0, 36 => 100.0}),
      alive?: true,
      class: 1,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # `metres` in front of the Soldier, who looks along -z
  defp foe(metres, attrs \\ %{}) do
    {x, y, z} = @at

    Map.merge(
      %{
        guid: @foe,
        type: :creature,
        entity_type: 0,
        position: {x, y, z - metres},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 218,
        level: 20,
        health: 50_000,
        max_health: 50_000,
        shield: 0,
        max_shield: 0,
        properties: %{35 => 100.0},
        alive?: true,
        vitals: %{}
      },
      attrs
    )
  end

  # The actions of the first execution. `roll`: what the world's dice say.
  defp use_tool(spell, foe, roll \\ fn _from, to -> to end) do
    soldier = soldier()
    units = [soldier, foe]
    counter = :counters.new(1, [])

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: roll,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }

    request = %{
      spell4_id: spell,
      target_id: foe.guid,
      primary_target_id: foe.guid,
      position: @at,
      rotation: {0.0, 0.0, 0.0},
      client_cast_id: 1
    }

    {caster, actions} = Caster.cast(Caster.new(), request, soldier, 0)
    [{delay, id} | _] = for {:schedule, delay, id} <- actions, do: {delay, id}
    {_caster, actions} = Caster.execute(caster, id, soldier, delay, world)
    actions
  end

  defp told(actions),
    do: for({:path_tool_hit, spell, [_ | _] = units} <- actions, do: {spell, units})

  defp told_at_impact(actions),
    do: for({:impact, ms, @foe, landed, _} <- actions, used <- told(landed), do: {ms, used})

  test "a tool without damage hits as its missile lands" do
    actions = use_tool(@destabilizer, foe(20.0))
    assert [{ms, {@destabilizer, [@foe]}}] = told_at_impact(actions)
    assert ms > 0
    assert told(actions) == []
  end

  test "a unit that deflects one of two damage rows is hit, one that deflects both is not" do
    wary = foe(8.0, %{properties: %{35 => 100.0, 101 => 0.5}})

    # The first `n` rolls of a chance succeed: each damage row rolls for the deflect first.
    told_after = fn n ->
      rolls = :counters.new(1, [])

      dice = fn
        1, 10_000 ->
          :counters.add(rolls, 1, 1)
          if :counters.get(rolls, 1) <= n, do: 1, else: 9_999

        from, _to ->
          from
      end

      actions = use_tool(@chain_gun, wary, dice)
      told(actions) ++ Enum.map(told_at_impact(actions), &elem(&1, 1))
    end

    assert told_after.(0) == [{@chain_gun, [@foe]}]
    assert told_after.(1) == [{@chain_gun, [@foe]}]
    assert told_after.(2) == []
  end

  test "a Proxy row and a Proc row are no hit by themselves" do
    for {spell, type} <- [{@extinguisher, 0x1A}, {@lightning_shield, 0x0E}] do
      rows = for %{effectType: ^type} = row <- Store.get_spell4_effects(spell), do: row
      assert rows != []
      refute Enum.any?(rows, &SwatTools.lands?/1)
    end
  end

  test "the extinguisher's water reaches a plant 750 ms after the cone" do
    actions = use_tool(@extinguisher, foe(6.0, %{creature_id: 30_416, faction: 502}))
    assert [750] = for({:delayed_cast, ms, %{spell4_id: @doused}} <- actions, do: ms)
    assert told(actions) == []
  end
end
