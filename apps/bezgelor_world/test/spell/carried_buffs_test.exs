defmodule BezgelorWorld.Spell.CarriedBuffsTest do
  @moduledoc """
  The persistent buffs go with a player through a change of world, with the time they have left
  (`BezgelorWorld.Spell.CarriedBuffs`; GitHub #3151). The bit of the spells used here is put into the casting table
  by the test: data extracted before the extractor kept it has it for some spells only.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise
  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias BezgelorData.Store
  alias BezgelorCore.EntityId
  alias BezgelorWorld.Spell.{CarriedBuffs, Caster, PlayerProperties, Vital}

  # A Settler's Experience Station: experience for 10 minutes (row type 50), and two rows done at once, a use that
  # counts (Activate, 7) and the removal of its own earlier buff (80).
  @station 25_859
  # A Flask of Experience: 4 hours.
  @flask 52_848
  # A house's statue: health regeneration for an hour.
  @statue 31_164
  # A store toy's body aura, on until removed; its spell has a cooldown of 5 s.
  @toy 88_394
  # The Corrupted Laboratory's buff, "Fun in the Sun" (three stacks), a mount licence's, one won in the client's
  # minigame (cast method 5), and an Esper's Mirage (30 s, 79 Focus).
  @laboratory 73_300
  @stacking 44_161
  @licence 77_503
  @minigame 63_377
  @mirage 33_366
  @stormtalons_lair 382
  @table :bezgelor_data_spell4_casting
  @persistent 0x0800_0000

  setup do
    for spell <- [
          @station,
          @flask,
          @statue,
          @toy,
          @laboratory,
          @stacking,
          @licence,
          @minigame,
          @mirage
        ] do
      before = :ets.lookup(@table, spell)
      row = Store.get_spell4_casting(spell)

      :ets.insert(
        @table,
        {spell,
         Map.merge(row, %{ID: spell, propertyFlags: (row[:propertyFlags] || 0) ||| @persistent})}
      )

      on_exit(fn ->
        :ets.delete(@table, spell)
        :ets.insert(@table, before)
      end)
    end

    {:ok, id: 905_000 + System.unique_integer([:positive])}
  end

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp auras(zone, guid),
    do: zone |> state() |> get_in([:player_info, guid]) |> Map.get(:auras, %{}) |> Map.values()

  defp aura(zone, guid, spell), do: Enum.find(auras(zone, guid), &(&1.spell4_id == spell))
  defp now, do: System.monotonic_time(:millisecond)

  defp buffed(zone, guid, spell) do
    Instance.cast_spell(zone, guid, %{spell4_id: spell, target_id: guid, user_initiated: false})
    assert eventually(fn -> aura(zone, guid, spell) end, 3_000)
  end

  # (a Settler's buff asks for its holder's zone at every tick)
  defp arrive(zone, id, character \\ %{}),
    do:
      enter(zone, connection(),
        id: id,
        position: {0.0, 0.0, 0.0},
        character: Map.merge(%{world_zone_id: 35}, character)
      )

  defp change_auras(zone, guid, fun) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      update_in(
        state.player_info[guid].auras,
        &Map.new(&1, fn {key, aura} -> {key, fun.(aura)} end)
      )
    end)
  end

  defp caster_unit(id) do
    %{
      guid: EntityId.player(id),
      type: :player,
      entity_type: 20,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      properties: PlayerProperties.base(1, 50),
      alive?: true,
      in_combat?: false
    }
  end

  # The player's change of world, as `BezgelorProtocol.Teleport` and the world entry do it.
  defp travel(from, to, id, guid, class \\ 1) do
    assert {:ok, entity, spell_state, _spec} =
             Instance.transfer_out(from, guid, :with_spec, from == to)

    new = change_unit_id(id)

    character = %{
      id: id,
      name: "Traveller",
      race: 1,
      sex: 0,
      class: class,
      level: 20,
      faction_id: 167,
      world_zone_id: 35,
      login: false
    }

    assert :ok =
             Instance.enter(
               to,
               %{entity | guid: new},
               character,
               connection(),
               %{},
               nil,
               spell_state
             )

    _ = Instance.info(to)
    {new, spell_state}
  end

  test "of/2: the timed buffs of persistent spells, once per cast, with their rows' ends" do
    base = %{
      spell4_id: @station,
      effect_id: 1,
      cast_key: {5, 9},
      applied_at: 10,
      expires_at: 60_000,
      stacks: 1
    }

    auras =
      [
        base,
        %{base | effect_id: 2, expires_at: 90_000, stacks: 3},
        # (until removed, nearly over, not persistent)
        %{base | spell4_id: @flask, expires_at: nil},
        %{base | spell4_id: @statue, expires_at: 900},
        %{base | spell4_id: 1}
      ]
      |> Enum.with_index()
      |> Map.new(fn {aura, i} -> {i, aura} end)

    assert [%{spell4_id: @station, stacks: 3, rows: %{1 => 60_000, 2 => 90_000}} = carried] =
             CarriedBuffs.of(auras, 100)

    # Of what lasts until removed only what a player wears goes along.
    worn = %{0 => %{base | spell4_id: @toy, expires_at: nil}}
    assert [%{spell4_id: @toy, rows: %{1 => nil}} = toy] = CarriedBuffs.of(worn, 100)
    assert %{carried_rows: %{1 => 0}} = CarriedBuffs.request(toy, 7, 70_000)

    # A row whose time ran out on the way stays behind, and so does the whole buff.
    assert %{carried_rows: %{2 => 20_000}, carried_stacks: 3, target_id: 7} =
             CarriedBuffs.request(carried, 7, 70_000)

    assert CarriedBuffs.request(carried, 7, 90_000) == nil
  end

  test "a row with exactly a second left keeps its deadline through application" do
    carried = %{spell4_id: @station, stacks: 1, rows: %{1 => 10_000}}
    refute CarriedBuffs.request(carried, 7, 9_001)
    request = CarriedBuffs.request(carried, 7, 9_000)
    assert request.carried_rows == %{1 => 1_000}

    aura = %{
      caster_guid: 7,
      spell4_id: @station,
      effect_id: 1,
      effect_unique_id: 2,
      duration: 1_000,
      type: 50
    }

    marked = CarriedBuffs.mark(aura, request)
    {auras, _} = BezgelorWorld.Spell.Auras.add(%{}, marked, 9_100, marked.carried)
    assert auras[2].expires_at == 10_000
  end

  test "a periodic buff keeps its next tick across two transfers without catching up missed ticks" do
    aura = %{
      caster_guid: 7,
      spell4_id: @statue,
      effect_id: 1,
      effect_unique_id: 2,
      periodic: %{tick_ms: 2_500, kind: :heal},
      duration: 12_000,
      type: 4
    }

    restore = fn auras, left, arrived ->
      [buff] = CarriedBuffs.of(auras, left)
      request = CarriedBuffs.request(buff, 7, arrived)
      marked = CarriedBuffs.mark(aura, request)
      {restored, _} = BezgelorWorld.Spell.Auras.add(%{}, marked, arrived, marked.carried)
      restored
    end

    {start, _} = BezgelorWorld.Spell.Auras.add(%{}, aura, 0)
    assert start[2].next_tick_at == 2_500
    first = restore.(start, 500, 1_100)
    assert first[2].next_tick_at == 2_500
    second = restore.(first, 2_000, 8_100)
    assert second[2].next_tick_at == 10_000
    assert second[2].expires_at == 12_000
    assert {^second, []} = BezgelorWorld.Spell.Auras.advance_ticks(second, 9_999)
    assert {_, [_]} = BezgelorWorld.Spell.Auras.advance_ticks(second, 10_000)
  end

  test "the cast restoring a periodic row passes its next tick to the aura", %{id: id} do
    # Mending Probes' periodic heal (Spell.AuraEffectsTest), as a carried row.
    unit = caster_unit(id)
    spell = 41_334
    row = Enum.find(Store.get_spell4_effects(spell), &(&1[:effectType] == 0x0A))
    buff = %{spell4_id: spell, stacks: 1, rows: %{row.id => 12_000}, ticks: %{row.id => 2_000}}
    request = CarriedBuffs.request(buff, unit.guid, 1_100)
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 1_100)
    assert {:schedule, 0, cast_id} = List.keyfind(actions, :schedule, 0)
    {_, actions} = Caster.execute(caster, cast_id, unit, 1_100)

    assert [%{periodic: %{kind: :heal, tick_ms: 2_000}, carried_tick: 2_000} = aura] =
             for({:apply_aura, _, aura} <- actions, do: aura)

    {auras, _} = BezgelorWorld.Spell.Auras.add(%{}, aura, 1_100, aura.carried)
    assert [%{next_tick_at: 2_000, expires_at: 12_000}] = Map.values(auras)
  end

  test "a queued restoration belongs only to the visit that requested it", %{id: id} do
    zone = start_zone([])
    guid = arrive(zone, id)
    old = state(zone).player_info[guid].monitor
    buffed(zone, guid, @flask)
    {:ok, _, %{carried_buffs: [_ | _] = carried}, _} = Instance.transfer_out(zone, guid, :with_spec)
    assert arrive(zone, id) == guid
    refute state(zone).player_info[guid].monitor == old
    pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    send(pid, {:carried_buffs, guid, old, carried})
    refute aura(zone, guid, @flask)
    refute Enum.any?(state(zone).player_info[guid].caster.pending, fn {_, cast} ->
             cast.spell4.id == @flask
           end)
  end

  test "a buff goes on in the next world for the time it has left, and does nothing else again",
       %{id: id} do
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    old = buffed(from, guid, @station)
    assert old.expires_at - now() > 590_000

    # (Ten minutes less six: the ends are what travels.)
    ends = now() + 240_000

    :sys.replace_state(
      Instance.via_tuple(elem(from, 0), elem(from, 1)),
      &put_in(&1.player_info[guid].auras[old.effect_unique_id].expires_at, ends)
    )

    {new, _} = travel(from, to, id, guid)
    assert eventually(fn -> aura(to, new, @station) end, 3_000)
    # Its lasting row alone: neither the Activate nor the removal ran again.
    assert [%{type: 50, caster_guid: ^new} = aura] =
             Enum.filter(auras(to, new), &(&1.spell4_id == @station))

    assert_in_delta aura.expires_at, ends, 1_500
    # The client learns of it from the ServerSpellGo of that cast.
    cast_id = aura.cast_id
    assert_receive {:sent, :server_spell_go, <<^cast_id::little-32, _::binary>>, _}, 5_000
    assert script_errors(to) == []
  end

  test "a wake that loads the same instance again keeps it too, and it stays one buff", %{id: id} do
    zone = start_zone([])
    guid = arrive(zone, id)
    buffed(zone, guid, @flask)
    {new, _} = travel(zone, zone, id, guid)
    assert eventually(fn -> aura(zone, new, @flask) end, 3_000)

    assert [_] =
             zone
             |> auras(new)
             |> Enum.filter(&(&1.spell4_id == @flask))
             |> Enum.uniq_by(& &1.cast_key)
  end

  test "an immediate second transfer takes the restored buff with its original deadline", %{id: id} do
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    ends = buffed(from, guid, @flask).expires_at
    {new, _} = travel(from, to, id, guid)
    {^guid, _} = travel(to, from, id, new)
    assert [%{expires_at: ^ends}] = Enum.filter(auras(from, guid), &(&1.spell4_id == @flask))
  end

  test "a toy's aura goes on until it is removed, while its spell's cooldown still runs", %{
    id: id
  } do
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    assert buffed(from, guid, @toy).expires_at == nil
    {new, %{cooldowns: %{@toy => ready}}} = travel(from, to, id, guid)
    assert ready > now()
    assert eventually(fn -> aura(to, new, @toy) end, 3_000)
    assert aura(to, new, @toy).expires_at == nil
    # The cooldown came along and was not started again.
    assert state(to).player_info[new].caster.cooldowns[@toy] == ready
  end

  test "a buff of a spell without the bit stays behind", %{id: id} do
    :ets.insert(@table, {@station, %{ID: @station, propertyFlags: 0x20}})
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    buffed(from, guid, @station)
    {new, spell_state} = travel(from, to, id, guid)
    assert spell_state.carried_buffs == []
    refute eventually(fn -> aura(to, new, @station) end, 600)
  end

  test "a statue's buff ends at the entry of a dungeon, an adventure or a raid, a flask's does not" do
    carried = for spell <- [@statue, @flask], do: %{spell4_id: spell, stacks: 1, rows: %{1 => 5}}

    for kind <- [:dungeon, :adventure, :raid],
        do: assert([%{spell4_id: @flask}] = CarriedBuffs.admitted(carried, kind))

    for kind <- [nil, :expedition, :pvp],
        do: assert(CarriedBuffs.admitted(carried, kind) == carried)
  end

  test "the laboratory's buff stays outside a dungeon and the flask's comes in", %{id: id} do
    from = start_zone([])
    dungeon = start_zone(world_id: @stormtalons_lair, instance_id: 900_000 + rem(id, 90_000))
    guid = arrive(from, id)
    buffed(from, guid, @laboratory)
    buffed(from, guid, @flask)
    {new, spell_state} = travel(from, dungeon, id, guid)
    assert [@laboratory, @flask] = Enum.map(spell_state.carried_buffs, & &1.spell4_id)
    assert eventually(fn -> aura(dungeon, new, @flask) end, 3_000)
    refute aura(dungeon, new, @laboratory)
  end

  test "a buff arrives with the stacks it had", %{id: id} do
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    buffed(from, guid, @stacking)

    change_auras(
      from,
      guid,
      &if(&1.spell4_id == @stacking, do: Map.put(&1, :stacks, 2), else: &1)
    )

    {new, _} = travel(from, to, id, guid)
    assert eventually(fn -> aura(to, new, @stacking) end, 3_000)
    assert [2, 2] = for(%{spell4_id: @stacking} = aura <- auras(to, new), do: aura.stacks)
  end

  test "a mount licence's buff goes along with data that lacks its bit, and unlocks nothing again",
       %{id: id} do
    :ets.delete(@table, @licence)
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    buffed(from, guid, @licence)
    {new, %{carried_buffs: [%{spell4_id: @licence, rows: rows}]}} = travel(from, to, id, guid)
    # (its Fluff row, not the UnlockMount)
    assert Map.keys(rows) == [202_577]
    assert eventually(fn -> aura(to, new, @licence) end, 3_000)
  end

  test "a buff won in the client's minigame goes on without another", %{id: id} do
    to = start_zone([])
    [%{id: row} | _] = Store.get_spell4_effects(@minigame)
    carried = [%{spell4_id: @minigame, stacks: 1, rows: %{row => now() + 600_000}}]

    character = %{
      id: id,
      name: "Traveller",
      race: 1,
      sex: 0,
      class: 1,
      level: 20,
      faction_id: 167,
      world_zone_id: 35
    }

    guid = EntityId.player(id)

    player = %BezgelorCore.Entity{
      guid: guid,
      type: :player,
      name: "Traveller",
      level: 20,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      health: 1000,
      max_health: 1000
    }

    assert :ok =
             Instance.enter(to, player, character, connection(), %{}, nil, %{
               carried_buffs: carried
             })

    assert eventually(fn -> aura(to, guid, @minigame) end, 3_000)
  end

  test "an Esper's Mirage takes its Focus once", %{id: id} do
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id, %{class: 3, level: 20})
    buffed(from, guid, @mirage)
    {new, _} = travel(from, to, id, guid, 3)
    # (read in the state in which the buff is first there: Focus comes back by itself)
    assert info =
             eventually(
               fn -> if aura(to, new, @mirage), do: state(to).player_info[new] end,
               3_000
             )

    assert info.vitals[Vital.focus()] in [nil, info.properties[5]]
  end

  test "a carried cast goes off at once and is told to no quest step and no proc", %{id: id} do
    [%{id: row}] = Store.get_spell4_effects(@toy)
    unit = caster_unit(id)
    toy = CarriedBuffs.request(%{spell4_id: @toy, stacks: 1, rows: %{row => nil}}, unit.guid, 0)

    done = fn request ->
      {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
      assert {:schedule, at, cast_id} = List.keyfind(actions, :schedule, 0)
      {_caster, actions} = Caster.execute(caster, cast_id, unit, at)
      {at, for(action <- actions, is_tuple(action), uniq: true, do: elem(action, 0))}
    end

    assert {0, carried} = done.(toy)
    assert :apply_aura in carried
    refute :spell_success in carried
    refute :cast_executed in carried

    # The same spell cast anew waits for its cast time and is told.
    assert {1_000, anew} = done.(%{spell4_id: @toy, target_id: unit.guid, user_initiated: false})
    assert :spell_success in anew and :cast_executed in anew
  end

  test "restoring a disguise retains its cast and stacks without repeating its delay", %{id: id} do
    # Polymorph to splorg normally lands as an impact (SpellLifecycleTest).
    unit = caster_unit(id)
    spell = 47_545
    row = Enum.find(Store.get_spell4_effects(spell), &(&1[:effectType] == 31))
    carried = %{spell4_id: spell, stacks: 2, rows: %{row.id => 12_000}}
    request = CarriedBuffs.request(carried, unit.guid, 1_000)
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 1_000)
    assert {:schedule, 0, cast_id} = List.keyfind(actions, :schedule, 0)
    {_, actions} = Caster.execute(caster, cast_id, unit, 1_000)

    assert [%{cast_id: ^cast_id, single_cast: true, carried: 2, disguise: 32_327}] =
             for({:apply_aura, _, aura} <- actions, do: aura)
  end

  test "the log says at start-up when the data has not the bit" do
    refute capture_log(&CarriedBuffs.check_data/0) =~ "Extract the client's tables again"
    :ets.delete(@table, @flask)
    assert capture_log(&CarriedBuffs.check_data/0) =~ "Extract the client's tables again"
  end

  test "written down in the game are the long ones, not a class ability's" do
    aura = %{
      spell4_id: @flask,
      effect_id: 1,
      cast_key: {5, 9},
      expires_at: 400_000,
      duration: 300_000,
      stacks: 1
    }

    assert CarriedBuffs.lasting?(aura)
    refute CarriedBuffs.lasting?(%{aura | spell4_id: @mirage, duration: 30_000})
    refute CarriedBuffs.lasting?(%{aura | spell4_id: 1})
    assert CarriedBuffs.lasting?(%{aura | spell4_id: @toy, duration: 0, expires_at: nil})
    refute CarriedBuffs.lasting?(%{aura | duration: 0, expires_at: nil})
    auras = %{1 => aura, 2 => %{aura | spell4_id: @mirage, duration: 30_000, cast_key: {5, 10}}}
    assert [%{spell4_id: @flask}] = CarriedBuffs.lasting(auras, 0)
    assert [_, _] = CarriedBuffs.of(auras, 0)
  end

  test "rows/2: a carried cast's own rows without delay and conditions, any other cast's as they are" do
    gates = %{delayTime: 300, prerequisiteIdCasterApply: 5, prerequisiteIdTargetApply: 6}

    rows = [
      Map.merge(gates, %{id: 1, durationTime: 600_000, targetFlags: 2}),
      %{id: 2, durationTime: 0}
    ]

    assert CarriedBuffs.rows(rows, nil) == rows

    assert CarriedBuffs.rows(rows, %{1 => 5_000}) == [
             %{
               id: 1,
               durationTime: 5_000,
               targetFlags: 1,
               delayTime: 0,
               prerequisiteIdCasterApply: 0,
               prerequisiteIdTargetApply: 0
             }
           ]
  end
end
