defmodule BezgelorWorld.Spell.FieldsOfWhoLeavesTest do
  @moduledoc """
  A field that stands ends when its caster leaves the zone, by a teleport or by a logout: its unit goes, what it put on the units
  inside goes, and the others are sent its ServerSpellFinish. Nothing looks after it any more once its caster is gone.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @caster 17_511
  @viewer 17_512
  @here {1000.0, 10.0, 1000.0}
  # 5 m ahead of the caster, who faces yaw 0.
  @near {1000.0, 10.0, 995.0}

  # {name, class, press, field, its unit, who stands in it}
  @fields [
    {"Mind Over Body's lantern", 3, 54_904, 54_912, 33_854, :ally},
    {"Defense Grid", 1, 57_685, 57_685, 16_623, :ally},
    {"Energy Auger", 2, 34_426, 82_830, nil, :ally},
    {"Locus of Power", 3, 88_251, 88_379, 12_045, nil},
    {"Portable Black Hole", 2, 88_033, 88_034, nil, :foe},
    {"Electro-Drill", 2, 87_977, 87_970, 67_771, nil}
  ]

  for {name, class, press, field, unit, inside} <- @fields, way <- [:teleport, :logout] do
    test "#{name} ends with its caster's #{way}" do
      {zone, world} = start_zone()

      caster =
        enter_player(zone, @caster,
          class: unquote(class),
          level: 50,
          health: 100_000,
          position: @here,
          report: false
        )

      viewer = enter_player(zone, @viewer, level: 50, position: @near)

      foe =
        if unquote(inside) == :foe,
          do: spawn_creature(world, @near, level: 50, health: 50_000_000)

      held = %{ally: viewer, foe: foe}[unquote(inside)]

      cast(zone, caster, {:spell4, unquote(press)}, held || 0)

      id =
        eventually(
          fn -> standing(zone, caster, unquote(field)) end,
          5_000,
          "the field does not stand"
        )

      if held,
        do:
          eventually(
            fn -> has?(zone, held, unquote(field)) end,
            2_000,
            "nobody got what the field gives"
          )

      if unquote(unit), do: assert(units(zone, unquote(unit)) != [])
      flush_sent()

      case unquote(way) do
        :teleport -> {:ok, _, _, _} = Instance.transfer_out(zone, caster, :with_spec)
        :logout -> {:ok, _} = Instance.leave(zone, caster)
      end

      if held,
        do: refute(has?(zone, held, unquote(field)), "what the field gave stays without it")

      if unquote(unit), do: assert(units(zone, unquote(unit)) == [], "the field's unit stays")

      assert Enum.count(
               collect(300, @viewer),
               &match?({:server_spell_finish, <<^id::little-32, _::binary>>}, &1)
             ) == 1,
             "the others were not told once that the field is over"
    end
  end

  test "a Warrior who enters again in place of their old unit ends its field for the others, and is told nothing" do
    {zone, _world} = start_zone()
    warrior = enter_player(zone, @caster, class: 1, level: 50, position: @here)
    ally = enter_player(zone, @viewer, level: 50, position: @near)
    cast(zone, warrior, {:spell4, 57_685})
    id = eventually(fn -> standing(zone, warrior, 57_685) end)
    eventually(fn -> has?(zone, ally, 57_685) end)
    flush_sent()

    enter_player(zone, @caster, class: 1, level: 50, position: @here)
    refute has?(zone, ally, 57_685)
    assert units(zone, 16_623) == []

    sent =
      for {:sent, who, :server_spell_finish, <<^id::little-32, _::binary>>} <- sent(300), do: who

    assert sent == [@viewer]
  end

  # Every packet of the next `ms`, with whom it went to.
  defp sent(ms) do
    Process.sleep(ms)
    {:messages, messages} = Process.info(self(), :messages)
    messages
  end

  defp standing(zone, caster, field) do
    finishing = zone_state(zone).player_info[caster].caster.finishing

    Enum.find_value(finishing, fn {id, entry} ->
      match?(%{standing: %{cast: %{spell4: %{id: ^field}}}}, entry) && id
    end)
  end

  defp has?(zone, guid, field) do
    unit = zone_state(zone).player_info[guid] || creature(zone, guid)
    Enum.any?(Map.get(unit, :auras, %{}), fn {_, aura} -> aura.spell4_id == field end)
  end

  defp units(zone, creature_id),
    do:
      for(
        {guid, %{entity: %{creature_id: ^creature_id}}} <-
          zone_state(zone).zone_creatures.creatures,
        do: guid
      )
end
