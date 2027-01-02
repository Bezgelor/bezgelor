defmodule BezgelorWorld.Spell.AugmentedBladeCutoffTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.Instance

  @blade 30_896
  @blade_on 79_753
  @blade_off 57_357
  @link_base_rank 53_599
  @link_top_rank 57_722
  @link_off 79_789
  @link_base_rank_on 79_790
  @link_top_rank_on 79_824
  @kinetic_energy 6
  @rage 79_757
  @overdrive 42_908
  @overdrive_fixture_id 1_000_001

  test "the live toggle stays on at 250 energy and invokes its off spell below it" do
    {zone, player} = warrior_with_rage()

    edit_zone(zone, fn state ->
      # Both transitions happen before another scheduled drain can run.
      state = put_in(state.player_info[player].vitals[@kinetic_energy], 251)

      {:noreply, at_threshold} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1}, state)

      assert @blade_on in Auras.spell_ids(at_threshold.player_info[player].auras)
      refute pending_off?(at_threshold, player)

      {:noreply, below_threshold} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1}, at_threshold)

      below_threshold
    end)

    eventually(fn -> @blade_on not in spells(zone, player) end, 2_000)
    eventually(fn -> count(zone, player) == 0 end, 5_000)
  end

  test "a drain step that crosses the cutoff turns it off at once, not at the next resource step" do
    {zone, player} = warrior_with_rage()

    edit_zone(zone, fn state ->
      now = System.monotonic_time(:millisecond)

      # One step due now, from 260 to 230.
      state =
        update_in(state.player_info[player], fn info ->
          info
          |> put_in([:vitals, @kinetic_energy], 260.0)
          |> Map.merge(%{kinetic_gain_at: now - 1_500, kinetic_step: now})
          |> Map.delete(:kinetic_drain_at)
        end)

      refute pending_off?(state, player)
      {:noreply, state} = Instance.handle_info({:kinetic_step, player, now}, state)
      assert state.player_info[player].vitals[@kinetic_energy] == 230.0
      assert pending_off?(state, player), "the step did not check the cutoff"
      state
    end)

    eventually(fn -> @blade_on not in spells(zone, player) end, 2_000)
  end

  test "a Warrior who dies with it on wakes without energy, and it turns itself off" do
    {zone, player} = warrior_with_rage()
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert zone_state(zone).player_info[player].vitals[@kinetic_energy] == 0
    Instance.resurrect(zone, player, 1)
    eventually(fn -> zone_state(zone).player_info[player].ghost == nil end)
    eventually(fn -> @blade_on not in spells(zone, player) end, 2_000)
    eventually(fn -> count(zone, player) == 0 end, 5_000)
  end

  test "Overdrive allows zero energy and the cutoff still runs when Overdrive expires at zero" do
    {zone, player} = warrior_with_rage()
    starting_count = count(zone, player)

    edit_zone(zone, fn state ->
      state = add_overdrive(state, player)

      {:noreply, state} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1_000}, state)

      state
    end)

    eventually(fn -> count(zone, player) > starting_count end, 2_000)
    assert @blade_on in spells(zone, player)
    assert zone_state(zone).player_info[player].vitals[@kinetic_energy] == 0

    edit_zone(zone, fn state ->
      put_in(
        state.player_info[player].auras[@overdrive_fixture_id].expires_at,
        System.monotonic_time(:millisecond)
      )
    end)

    eventually(fn -> @blade_on not in spells(zone, player) end, 2_000)
    eventually(fn -> count(zone, player) == 0 end, 5_000)
  end

  test "Power Link remains on at 250 Kinetic Energy and clears its periodic effects below 250" do
    {zone, player} = warrior_with_link(@link_base_rank, @link_base_rank_on, 210_455)

    edit_zone(zone, fn state ->
      state = put_in(state.player_info[player].vitals[@kinetic_energy], 251)

      {:noreply, at_threshold} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1}, state)

      assert @link_base_rank_on in Auras.spell_ids(at_threshold.player_info[player].auras)
      refute pending_off?(at_threshold, player, @link_off)

      {:noreply, below_threshold} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1}, at_threshold)

      below_threshold
    end)

    assert_link_off(zone, player, @link_base_rank, @link_base_rank_on)
  end

  test "upgraded Power Link stays on at zero during Overdrive and stops after Overdrive expires" do
    {zone, player} = warrior_with_link(@link_top_rank, @link_top_rank_on, 210_642)

    edit_zone(zone, fn state ->
      {:noreply, under_overdrive} =
        Instance.handle_cast(
          {:change_vital, player, @kinetic_energy, -1_000},
          add_overdrive(state, player)
        )

      assert under_overdrive.player_info[player].vitals[@kinetic_energy] == 0
      assert @link_top_rank_on in Auras.spell_ids(under_overdrive.player_info[player].auras)
      refute pending_off?(under_overdrive, player, @link_off)
      under_overdrive
    end)

    assert @link_top_rank_on in spells(zone, player)

    edit_zone(zone, fn state ->
      put_in(
        state.player_info[player].auras[@overdrive_fixture_id].expires_at,
        System.monotonic_time(:millisecond)
      )
    end)

    assert_link_off(zone, player, @link_top_rank, @link_top_rank_on)
  end

  defp warrior_with_link(spell, on, listener) do
    {zone, _} = start_zone()
    player = enter_player(zone, 13_302, class: 1, level: 50)
    Instance.change_vital(zone, player, @kinetic_energy, 1_000)
    cast(zone, player, {:spell4, spell})

    assert eventually(fn ->
             auras = Map.values(auras(zone, player))

             Enum.any?(auras, &match?(%{spell4_id: ^on, effect_id: ^listener}, &1)) and
               Enum.any?(auras, &match?(%{spell4_id: ^spell, periodic: %{kind: :proxy}}, &1))
           end)

    {zone, player}
  end

  defp assert_link_off(zone, player, spell, on) do
    assert eventually(fn ->
             active = spells(zone, player)
             on not in active and spell not in active
           end)
  end

  defp add_overdrive(state, player) do
    aura = %{
      effect_unique_id: @overdrive_fixture_id,
      spell4_id: @overdrive,
      caster_guid: player,
      cast_id: @overdrive_fixture_id,
      duration: 0
    }

    {auras, _} =
      Auras.add(state.player_info[player].auras, aura, System.monotonic_time(:millisecond))

    put_in(state.player_info[player].auras, auras)
  end

  defp warrior_with_rage do
    {zone, _} = start_zone()
    player = enter_player(zone, 13_301, class: 1, level: 50)
    Instance.change_vital(zone, player, @kinetic_energy, 1_000)
    cast(zone, player, @blade)
    eventually(fn -> count(zone, player) >= 2 end, 5_000)
    {zone, player}
  end

  defp pending_off?(state, player, off_spell \\ @blade_off) do
    Enum.any?(state.player_info[player].caster.pending, fn
      {_id, %{spell4: %{id: ^off_spell}}} -> true
      _ -> false
    end)
  end

  defp edit_zone({world, instance}, fun),
    do: :sys.replace_state(Instance.via_tuple(world, instance), fun)

  defp auras(zone, guid), do: zone_state(zone).player_info[guid][:auras] || %{}
  defp spells(zone, guid), do: Auras.spell_ids(auras(zone, guid))
  defp count(zone, guid), do: Map.get(Auras.stack_counts(auras(zone, guid)), @rage, 0)
end
