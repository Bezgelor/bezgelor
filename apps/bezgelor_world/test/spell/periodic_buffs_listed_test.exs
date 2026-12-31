defmodule BezgelorWorld.Spell.PeriodicBuffsListedTest do
  @moduledoc """
  A spell whose lasting rows only tick (a VitalModifier or a Proxy with a tickTime) is a buff the client shows, so its
  ServerSpellGo lists the row. The client makes a buff from the Go's entries (0x140718120, 0x140717990): with the rows
  left out, Shred's and Whiplash's Invigorate, Fatal Wounds, Follow Up, Regeneration and Nano Virus's regeneration
  worked and had no icon.

  Evidence: 1,120 retail fights on WildStar Logs. The spells of this kind that the retail clients logged a buff or debuff
  for are all of a buff or debuff class (Spell4Base spellClass 14, 36 to 39), and none has the bit of Spell4Aura.uiFlags
  (0x4) with which the client makes no buff (0x140568d03, 0x140717b53). Class 40 never was, though its ticks were logged.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 120_000

  # A player of each test's own: a press leaves its cooldown with the character.
  @id 7_791_000
  @pos {1000.0, 10.0, 1000.0}

  # {name, spell, its rows, who holds it, the rows' time}
  @buffs [
    {"Invigorate (Tier 8 Shred and Whiplash)", 70_831, [181_092], :self, 5_000},
    {"Nano Virus's regeneration", 79_002, [207_211], :self, 5_000},
    {"Follow Up", 60_868, [147_617], :self, 6_000},
    {"Regeneration", 60_900, [205_683], :self, 6_000},
    {"Fatal Wounds", 40_935, [91_495], :foe, 8_000},
    # beside an instant cooldown change, whose entry has no time
    {"Fixation Tier 4", 55_239, [131_855], :self, 12_000},
    {"Fixation Tier 8", 55_243, [131_860, 131_861], :self, 12_000},
    # beside a Proxy cast once, whose row says 25 ms
    {"Nano Field Tier 4", 60_243, [145_438], :self, 5_250}
  ]

  # Buffs that last until removed: {name, spell, its row}.
  @endless [
    {"Volatility Rising", 57_404, 137_102},
    {"Readiness", 57_139, 136_277},
    {"Energy Pulse", 79_284, 208_519}
  ]

  # Shown by the retail clients (the fights above).
  @retail_shown [40_935, 60_242, 60_756, 60_868, 60_900, 61_028, 70_831, 71_300] ++
                  [78_061, 78_062, 79_002, 79_973, 82_265, 82_399, 82_511, 88_270] ++
                  [55_239, 55_240, 55_241, 55_242, 55_243, 57_139, 57_404, 79_967, 82_564]

  # {what, spell}: not listed.
  @hidden [
    {"Power Link Tier 9, class 40, until removed", 57_722},
    {"Attrition's counter, class 40, until removed", 60_755},
    {"Accelerant, class 40, 9 s", 83_582},
    {"the first Accelerant, a buff class with uiFlags 0x4", 79_971},
    {"Electro-Drill's end, a buff class with uiFlags 0x4", 87_983},
    {"the Warrior's To the Pain, whose other row makes the buff", 41_137}
  ]

  for {name, spell, rows, holder, ms} <- @buffs do
    test "#{name}: the Go lists its rows for #{ms} ms, and the client is told when it ends" do
      packet_log()
      {zone, world_id} = start_zone()

      player =
        enter_player(zone, @id + unquote(spell),
          class: 5,
          level: 50,
          position: @pos,
          health: 1_000_000
        )

      foe = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), level: 50, health: 50_000_000)

      :ok =
        BezgelorWorld.Zone.Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))

      view(foe, zone_state(zone).player_info[player].connection)
      holder = if unquote(holder) == :self, do: player, else: foe
      # (Fixation is pressed in combat only)
      :sys.replace_state(
        server(zone),
        &%{&1 | players_in_combat: MapSet.put(&1.players_in_combat, player)}
      )

      flush_sent()

      cast(zone, player, {:spell4, unquote(spell)}, holder)

      cast_id = started(unquote(spell), @id + unquote(spell))
      go = SpellPacketDecode.go(next(:server_spell_go, cast_id, @id + unquote(spell)))

      entries =
        for t <- go.targets,
            e <- t.effects,
            do: {t.unit_id, e.spell4_effect_id, e.time_remaining, e.damage}

      rows = unquote(rows)
      {ticking, beside} = Enum.split_with(entries, &(elem(&1, 1) in rows))
      assert ticking == for(row <- rows, do: {holder, row, unquote(ms), nil})

      # Fixation's instant rows beside them: the cooldown change (73) has no time, or the client would keep it for the
      # buff's; the Psi Points (1) have the buff's, as any instant row beside a buff. The others have none beside.
      types =
        for {_, row, left, _} <- beside,
            {:ok, %{effectType: type}} = Store.get(:spell4_effects, row),
            do: {type, left}

      assert Enum.sort(types) ==
               if(unquote(spell) in 55_239..55_243, do: [{1, unquote(ms)}, {73, 0}], else: [])

      # Its end: the buff's removal first, then the cast's Finish (which would drop the buff with it).
      assert [removed, :server_spell_finish] = ends(cast_id, @id + unquote(spell))
      assert removed in [:server_spell_buff_remove, :server_spell_buff_remove_single]
    end
  end

  for {name, spell, row} <- @endless do
    test "#{name}: the Go lists its row without an end, and the client is told when it goes" do
      packet_log()
      {zone, _world_id} = start_zone()

      player =
        enter_player(zone, @id + unquote(spell),
          class: 2,
          level: 50,
          position: @pos,
          health: 1_000_000
        )

      # What each needs to stay on: 30 to 70 Volatility, or a fight.
      :sys.replace_state(server(zone), fn state ->
        state = put_in(state.player_info[player].vitals[6], 50.0)
        %{state | players_in_combat: MapSet.put(state.players_in_combat, player)}
      end)

      flush_sent()
      cast(zone, player, {:spell4, unquote(spell)}, player)
      cast_id = started(unquote(spell), @id + unquote(spell))
      go = SpellPacketDecode.go(next(:server_spell_go, cast_id, @id + unquote(spell)))

      entries =
        for t <- go.targets, e <- t.effects, do: {t.unit_id, e.spell4_effect_id, e.time_remaining}

      # (-1: until removed)
      assert entries == [{player, unquote(row), -1}]

      send(server(zone), {:spec_auras, player, [unquote(spell)], []})

      assert Enum.any?(
               ends(cast_id, @id + unquote(spell)),
               &(&1 in [:server_spell_buff_remove, :server_spell_buff_remove_single])
             )
    end
  end

  test "every periodic row the retail clients showed gives an entry with its aura, for the aura's own time" do
    unit = %{
      guid: 1,
      type: :player,
      level: 50,
      health: 500,
      max_health: 1_000,
      properties: %{},
      alive?: true
    }

    for id <- @retail_shown do
      {:ok, spell} = Store.get(:spells, id)

      for effect <- Store.get_spell4_effects(id),
          effect.effectType in [1, 26],
          AuraEffects.periodic?(effect) do
        target = %{unit: unit, effects: []}
        # (whether a row lands on this unit is not the question here)
        effect = Map.drop(effect, [:prerequisiteIdTargetApply, :prerequisiteIdCasterPersistence])

        {[listed], actions, _} =
          AuraEffects.apply(effect, 7, target, 0, spell, unit, {[target], [], []})

        assert [aura] = for({:apply_aura, 1, aura} <- actions, do: aura), "#{id}: no aura"

        assert [%{effect_unique_id: 7} = entry] = listed.effects,
               "#{id}: the Go would not list row #{effect.id}"

        assert entry.time_remaining == if(aura.duration > 0, do: aura.duration, else: -1), "#{id}"
      end
    end
  end

  for {what, spell} <- @hidden do
    test "not listed: #{what}" do
      {:ok, spell} = Store.get(:spells, unquote(spell))

      unit = %{
        guid: 1,
        type: :player,
        level: 50,
        health: 500,
        max_health: 1_000,
        properties: %{},
        alive?: true
      }

      rows =
        Enum.filter(
          Store.get_spell4_effects(spell.id),
          &(&1.effectType in [1, 26] and AuraEffects.periodic?(&1))
        )

      assert rows != []

      for effect <- rows do
        effect = Map.drop(effect, [:prerequisiteIdTargetApply, :prerequisiteIdCasterPersistence])
        target = %{unit: unit, effects: []}

        {[listed], actions, _} =
          AuraEffects.apply(effect, 7, target, 0, spell, unit, {[target], [], []})

        assert [{:apply_aura, 1, _}] = actions
        assert listed.effects == [], "the Go would list row #{effect.id}"
      end
    end
  end

  defp server({world_id, instance}),
    do: GenServer.whereis(BezgelorWorld.Zone.Instance.via_tuple(world_id, instance))

  defp started(spell, id) do
    receive do
      {:sent, ^id, :server_spell_start, bin} ->
        start = SpellPacketDecode.start(bin)
        if start.spell4_id == spell, do: start.server_unique_id, else: started(spell, id)

      {:sent, ^id, :server_spell_confirm_cast, bin} ->
        SpellPacketDecode.confirm(bin).server_unique_id
    after
      30_000 -> flunk("the cast of #{spell} never started")
    end
  end

  defp next(opcode, cast_id, id) do
    receive do
      {:sent, ^id, ^opcode, <<^cast_id::little-32, _::binary>> = bin} -> bin
    after
      30_000 -> flunk("no #{opcode} for cast #{cast_id}")
    end
  end

  # What ends the cast on the client, in order, up to its Finish.
  defp ends(cast_id, id) do
    receive do
      {:sent, ^id, :server_spell_finish, <<^cast_id::little-32>>} ->
        [:server_spell_finish]

      {:sent, ^id, opcode, bin}
      when opcode in [:server_spell_buff_remove, :server_spell_buff_remove_single] ->
        if match?(<<^cast_id::little-32, _::binary>>, bin),
          do: [opcode | ends(cast_id, id)],
          else: ends(cast_id, id)

      {:sent, ^id, _, _} ->
        ends(cast_id, id)
    after
      30_000 -> flunk("the cast #{cast_id} never finished")
    end
  end
end
