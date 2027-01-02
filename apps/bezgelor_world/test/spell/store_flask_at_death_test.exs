defmodule BezgelorWorld.Spell.StoreFlaskAtDeathTest do
  @moduledoc """
  GitHub #4278: the experience flask of the store (Flask of Advancement, Spell4 87210 and 81727 to 81729) was gone after its
  player died. Its cast puts on a reward bonus, which outlasts a death, and two timed properties, which took the bonus
  with them as they ended. The cast stays whole now (`BezgelorWorld.Spell.Auras.ending_at_death/1`), through a wake at a
  Holo-Crypt as well; every other timed buff still ends at the death.

  The Flask of the Harvest (87213, 81829, 81831 and 81832) is a store flask too, a Fluff row without a value: it stays by
  its name (`BezgelorWorld.Harvest.Flask`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Death
  alias BezgelorWorld.Spell.Auras

  # Spell4 => {hours, its three rows}.
  @flasks %{
    87_210 => {1, [227_775, 227_776, 227_777]},
    81_727 => {3, [214_985, 214_986, 214_988]},
    81_728 => {6, [214_995, 214_996, 214_998]},
    81_729 => {10, [215_005, 215_006, 215_008]}
  }
  @six_hours 81_728
  # "Housing Warhorn Buff - Grit increase": one timed row, no reward bonus.
  @timed_buff 63_543
  @northern_wilds 426
  @casting :bezgelor_data_spell4_casting
  @persistent 0x0800_0000

  setup do
    saved = Application.get_env(:bezgelor_world, :death_overrides)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})

    on_exit(fn ->
      if saved,
        do: Application.put_env(:bezgelor_world, :death_overrides, saved),
        else: Application.delete_env(:bezgelor_world, :death_overrides)
    end)
  end

  # -- helpers -----------------------------------------------------------------------------------------

  defp auras(zone, guid, spell) do
    {world, instance} = zone
    info = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]
    for {_, %{spell4_id: ^spell} = aura} <- Map.get(info, :auras) || %{}, do: aura
  end

  # The rows of a spell a player has on, each with its end.
  defp ends(zone, guid, spell),
    do: Map.new(auras(zone, guid, spell), &{&1.effect_id, &1.expires_at})

  defp put_on(zone, guid, spell) do
    Instance.cast_spell(zone, guid, %{spell4_id: spell, target_id: guid, user_initiated: false})
    assert eventually(fn -> auras(zone, guid, spell) != [] end, 3_000), "#{spell} is not on"
  end

  defp die(zone, guid) do
    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    assert eventually(fn -> auras(zone, guid, @timed_buff) == [] end, 3_000)
  end

  defp aura(spell, cast, more),
    do: Map.merge(%{spell4_id: spell, cast_key: {1, cast}, expires_at: 10}, more)

  # -- tests -------------------------------------------------------------------------------------------

  test "the rule: a cast with a reward bonus or a licence stays whole, any other timed one ends" do
    bonus = aura(@six_hours, 1, %{reward_bonus: {1, 0.5}})
    beside = aura(@six_hours, 1, %{})
    # The same spell of another cast, without the bonus.
    another = aura(@six_hours, 2, %{})
    [first, second] = for _ <- 1..2, do: aura(@timed_buff, 3, %{})
    licence = aura(77_501, 4, %{})
    until_removed = aura(5, 5, %{expires_at: nil})

    all = [bonus, beside, another, first, second, licence, until_removed]
    ending? = Auras.ending_at_death(Map.new(Enum.with_index(all), fn {a, i} -> {i, a} end))

    assert Enum.map(all, ending?) == [false, false, true, true, true, false, false]
  end

  for {spell, {hours, rows}} <- @flasks do
    test "a death leaves the flask of #{hours} h whole, with its time, and ends another timed buff" do
      {spell, hours, rows} = {unquote(spell), unquote(hours), unquote(rows)}
      zone = start_zone()
      guid = enter(zone, connection())
      for id <- [spell, @timed_buff], do: put_on(zone, guid, id)
      before = ends(zone, guid, spell)
      assert before |> Map.keys() |> Enum.sort() == rows
      left = Enum.min(Map.values(before)) - System.monotonic_time(:millisecond)
      assert_in_delta left, hours * 3_600_000, 10_000

      die(zone, guid)
      assert ends(zone, guid, spell) == before
      assert Enum.any?(auras(zone, guid, spell), &match?(%{reward_bonus: {_, 0.5}}, &1))
    end
  end

  for {spell, hours} <- [{87_213, 1}, {81_829, 3}, {81_831, 6}, {81_832, 10}] do
    test "a death leaves the Flask of the Harvest of #{hours} h, with its time, and ends another timed buff" do
      {spell, hours} = {unquote(spell), unquote(hours)}
      zone = start_zone()
      guid = enter(zone, connection())
      for id <- [spell, @timed_buff], do: put_on(zone, guid, id)
      before = ends(zone, guid, spell)
      assert [ends_at] = Map.values(before)
      assert_in_delta ends_at - System.monotonic_time(:millisecond), hours * 3_600_000, 10_000

      die(zone, guid)
      assert ends(zone, guid, spell) == before
    end
  end

  test "the flask goes through a death and the wake at a Holo-Crypt, which loads the world again" do
    keep_persistent(@six_hours)
    id = 906_000 + System.unique_integer([:positive])

    zone =
      start_zone(
        world_id: @northern_wilds,
        instance_id: 800_000 + System.unique_integer([:positive])
      )

    guid = enter(zone, connection(), id: id)
    for spell <- [@six_hours, @timed_buff], do: put_on(zone, guid, spell)
    before = ends(zone, guid, @six_hours)
    assert map_size(before) == 3

    die(zone, guid)
    Instance.resurrect(zone, guid, Death.flag(:holocrypt))
    assert_receive {:teleport_to, %{source: :holocrypt, world_change: true}}, 5_000

    # As the connection does it (`BezgelorProtocol.Teleport` and the world entry).
    assert {:ok, entity, spell_state, _spec} =
             Instance.transfer_out(zone, guid, :with_spec, true)

    assert [%{spell4_id: @six_hours, rows: ^before}] = spell_state.carried_buffs
    woken = change_unit_id(id)

    character = %{
      id: id,
      name: "Woken",
      race: 1,
      sex: 0,
      class: 1,
      level: 3,
      faction_id: 167,
      login: false
    }

    :ok =
      Instance.enter(
        zone,
        %{entity | guid: woken},
        character,
        connection(),
        %{},
        nil,
        spell_state
      )

    assert eventually(fn -> map_size(ends(zone, woken, @six_hours)) == 3 end, 5_000)
    assert ends(zone, woken, @six_hours) == before
    assert auras(zone, woken, @timed_buff) == []
  end

  # The spell's persistent bit, also with data extracted before it was kept (`Spell.CarriedBuffs`).
  defp keep_persistent(spell) do
    before = :ets.lookup(@casting, spell)
    row = Store.get_spell4_casting(spell)
    flags = Bitwise.bor(row[:propertyFlags] || 0, @persistent)
    :ets.insert(@casting, {spell, Map.merge(row, %{ID: spell, propertyFlags: flags})})

    on_exit(fn ->
      :ets.delete(@casting, spell)
      :ets.insert(@casting, before)
    end)
  end
end
