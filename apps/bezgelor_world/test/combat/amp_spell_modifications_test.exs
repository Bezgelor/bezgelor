defmodule BezgelorWorld.Combat.AmpSpellModificationsTest do
  @moduledoc """
  The two ModifySpell AMPs of the class wheels in a real zone instance (`Spell.SpellModification`, #2590),
  each from its AMP's proc to the number it changes. Each row counts once: a cost lowered by 0 or 16, or a
  cast time shortened by 0 or 500 ms, fails here.

    * Unfair Advantage (Stalker AMP 865): entering stealth casts its buff 60985, whose row 148126 takes 8 off
      the Suit Power cost of the Stalker's attacks (group 327, at least 1) while the Stalker stays stealthed
      (prerequisite 8127). Nano Field's first press (39180) costs 20 Suit Power; from stealth it costs 12.
    * Inspirational Charge (Esper AMP 443): a landed Finisher casts its Empower 57753, whose row 208792 takes
      250 ms off the cast time of Telekinetic Strike and Mind Over Body (group 609, 1250 ms) for 5 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{Caster, Vital}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}

  @stalker 5
  @unfair_advantage 865
  @unfair_buff 60_985
  @unfair_row 148_126
  # Stealth - Stalker - Base - Offensive - Activate.
  @stealth 46_073
  @nano_field 23_523
  # Ruin and Phlebotomize (group 327): 40 and 5 Suit Power.
  @ruin 38_841
  @phlebotomize 38_899
  @suit_power 8

  @esper 3
  @inspirational_charge 443
  @empower 57_753
  @empower_row 208_792
  # Mind Burst (Spell4Base), a Finisher (group 236), pays Psi Points.
  @mind_burst 19_019
  @psi_points 6
  # Telekinetic Strike and Mind Over Body (group 609).
  @tk_strike 32_893
  @mind_over_body 32_820

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)
  defp info(zone, guid), do: zone_state(zone).player_info[guid]
  defp auras(zone, guid), do: Map.values(Map.get(info(zone, guid), :auras) || %{})
  defp unit(zone, guid), do: Instance.spell_world(:sys.get_state(via(zone))).unit.(guid)

  # The AMP's augment spell on the player, as `Zone.SpecHooks` puts it.
  defp put_amp(zone, guid, amp) do
    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    send(GenServer.whereis(via(zone)), {:spec_auras, guid, [], [augment]})

    eventually(
      fn -> Enum.any?(auras(zone, guid), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
      5_000,
      "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
    )
  end

  # `value` Suit Power, and none regained.
  defp set_suit_power(zone, guid, value) do
    :sys.replace_state(via(zone), fn state ->
      state
      |> put_in([:player_info, guid, :vitals, @suit_power], value)
      |> put_in([:player_info, guid, :properties, Vital.regen_property(@suit_power)], 0.0)
    end)
  end

  defp stealthed?(zone, guid), do: PlayerAuras.stealthed?(info(zone, guid))

  # A Stalker in stealth, with or without the AMP, Nano Field on the bar.
  defp stealthed_stalker(zone, character_id, amp?) do
    base = %{ActionSets.empty_set() | slots: %{0 => @nano_field}}
    :ok = Persistence.save(character_id, %{ActionSets.new_state() | sets: %{0 => base, 1 => base}})
    on_exit(fn -> Persistence.reset(character_id) end)
    guid = enter_player(zone, character_id, class: @stalker, level: 50, position: @pos)
    if amp?, do: put_amp(zone, guid, @unfair_advantage)

    cast(zone, guid, {:spell4, @stealth})
    eventually(fn -> stealthed?(zone, guid) end, 3_000, "the Stalker did not enter stealth")

    if amp?,
      do:
        eventually(
          fn -> Enum.any?(auras(zone, guid), &(&1.spell4_id == @unfair_buff)) end,
          3_000,
          "entering stealth did not put on Unfair Advantage's buff"
        )

    guid
  end

  defp suit_power_cost(spell4_id, unit) do
    assert [%{vital: @suit_power, amount: amount}] = Vital.costs(spell4_id, unit)
    amount
  end

  describe "Unfair Advantage" do
    test "from stealth Ruin costs 32 instead of 40, out of stealth 40 again", %{zone: zone} do
      guid = stealthed_stalker(zone, 77_483, true)
      unit = unit(zone, guid)

      assert unit.spell_mods == [{@unfair_row, 1}]
      assert suit_power_cost(@ruin, unit) == 32
      # 5 - 8, not below 1.
      assert suit_power_cost(@phlebotomize, unit) == 1

      # An attack ends the stealth, and the buff with it.
      Instance.default_attack(zone, guid)
      eventually(fn -> not stealthed?(zone, guid) end, 3_000, "stealth never ended")
      assert suit_power_cost(@ruin, unit(zone, guid)) == 40
      eventually(fn -> unit(zone, guid).spell_mods == [] end, 3_000, "the buff outlived the stealth")
    end

    test "the first Nano Field press from stealth takes 12 Suit Power", %{zone: zone} do
      guid = stealthed_stalker(zone, 77_481, true)
      set_suit_power(zone, guid, 40)
      cast(zone, guid, @nano_field)

      eventually(
        fn -> abs(info(zone, guid).vitals[@suit_power] - 28) < 0.01 end,
        3_000,
        "Suit Power after the press is not 28 (40 - 12)"
      )
    end

    test "without the AMP the press from stealth takes 20", %{zone: zone} do
      guid = stealthed_stalker(zone, 77_482, false)
      assert unit(zone, guid).spell_mods == []
      set_suit_power(zone, guid, 40)
      cast(zone, guid, @nano_field)

      eventually(
        fn -> abs(info(zone, guid).vitals[@suit_power] - 20) < 0.01 end,
        3_000,
        "Suit Power after the press is not 20 (40 - 20)"
      )
    end
  end

  describe "Inspirational Charge" do
    # The ms from the start of a cast to its execution, through `Caster.cast` with the zone's own unit.
    defp cast_ms(zone, guid, target, spell4_id) do
      world = Instance.spell_world(:sys.get_state(via(zone)))
      request = %{spell4_id: spell4_id, user_initiated: false, target_id: target}
      {_caster, actions} = Caster.cast(Caster.new(), request, world.unit.(guid), 0, world)

      assert [ms | _] = for({:schedule, ms, _cast} <- actions, do: ms),
             "#{spell4_id} did not start: #{inspect(actions)}"

      ms
    end

    test "a landed Finisher casts Telekinetic Strike and Mind Over Body 250 ms faster",
         %{zone: zone, world_id: world_id} do
      guid = enter_player(zone, 77_484, class: @esper, level: 50, position: @pos, health: 1_000_000)
      foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 50_000_000, level: 50)
      view(foe, info(zone, guid).connection)
      Instance.set_target(zone, guid, foe)
      put_amp(zone, guid, @inspirational_charge)

      # Telekinetic Strike at the foe, Mind Over Body (a heal) at the Esper.
      times = fn -> [cast_ms(zone, guid, foe, @tk_strike), cast_ms(zone, guid, guid, @mind_over_body)] end
      plain = times.()
      assert unit(zone, guid).spell_mods == []

      # A Finisher can be deflected: another one is cast until one lands (the proc has a 15 s window, so
      # it fires once).
      landed? =
        Enum.any?(1..6, fn n ->
          Instance.change_vital(zone, guid, @psi_points, 1_000)
          cast(zone, guid, @mind_burst, foe, n)

          Enum.any?(1..30, fn _ ->
            Process.sleep(50)
            Enum.any?(auras(zone, guid), &(&1.spell4_id == @empower))
          end)
        end)

      assert landed?, "no Finisher brought the Empower #{@empower}"
      assert unit(zone, guid).spell_mods == [{@empower_row, 1}]

      assert Enum.zip_with(plain, times.(), &(&1 - &2)) == [250, 250]
    end
  end
end
