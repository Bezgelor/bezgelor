defmodule BezgelorWorld.Spell.PeriodicBuffsListedTest do
  @moduledoc """
  A spell whose lasting rows only tick (a VitalModifier or a Proxy with a tickTime) is a buff the client shows, so its
  ServerSpellGo lists the row. The client makes a buff from the Go's entries (0x140718120, 0x140717990): with the rows
  left out, Shred's and Whiplash's Invigorate, Fatal Wounds, Follow Up, Regeneration and Nano Virus's regeneration
  worked and had no icon.

  Evidence: 1,120 retail fights on WildStar Logs. The spells of this kind that the retail clients logged a buff or debuff
  for are all of a buff or debuff class (Spell4Base spellClass 14, 36 to 39); class 40 never was, though its ticks were
  logged. Of those that last until removed some were shown and some not, so none is listed.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 120_000

  @id 7_791
  @pos {1000.0, 10.0, 1000.0}

  # {name, spell, its row, who holds it, the row's time}
  @buffs [
    {"Invigorate (Tier 8 Shred and Whiplash)", 70_831, 181_092, :self, 5_000},
    {"Nano Virus's regeneration", 79_002, 207_211, :self, 5_000},
    {"Follow Up", 60_868, 147_617, :self, 6_000},
    {"Regeneration", 60_900, 205_683, :self, 6_000},
    {"Fatal Wounds", 40_935, 91_495, :foe, 8_000}
  ]

  # Shown by the retail clients (the fights above), with a time. (Fixation, 55239 to 55243, is not listed: below.)
  @retail_shown [40_935, 60_242, 60_756, 60_868, 60_900, 61_028, 70_831, 71_300] ++
                  [78_061, 78_062, 79_002, 79_973, 82_265, 82_399, 82_511, 88_270]

  # {what, spell}: not listed.
  @hidden [
    {"Power Link Tier 9, class 40, until removed", 57_722},
    {"Attrition's counter, class 40, until removed", 60_755},
    {"Accelerant, class 40, 9 s", 83_582},
    {"Energy Pulse, a buff class, until removed", 79_284},
    {"the Warrior's To the Pain, whose other row makes the buff", 41_137},
    {"Fixation Tier 9, beside an instant cooldown change", 55_243}
  ]

  for {name, spell, row, holder, ms} <- @buffs do
    test "#{name}: the Go lists its row for #{ms} ms, and the client is told when it ends" do
      packet_log()
      {zone, world_id} = start_zone()
      player = enter_player(zone, @id, class: 5, level: 50, position: @pos, health: 1_000_000)
      foe = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), level: 50, health: 50_000_000)

      :ok =
        BezgelorWorld.Zone.Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))

      view(foe, zone_state(zone).player_info[player].connection)
      holder = if unquote(holder) == :self, do: player, else: foe
      flush_sent()

      cast(zone, player, {:spell4, unquote(spell)}, holder)

      cast_id = started(unquote(spell))
      go = SpellPacketDecode.go(next(:server_spell_go, cast_id))

      entries =
        for t <- go.targets,
            e <- t.effects,
            do: {t.unit_id, e.spell4_effect_id, e.time_remaining, e.damage}

      assert entries == [{holder, unquote(row), unquote(ms), nil}]

      # Its end: the buff's removal first, then the cast's Finish (which would drop the buff with it).
      assert [:server_spell_buff_remove_single, :server_spell_finish] == ends(cast_id)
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
      unit = %{guid: 1, type: :player, level: 50, health: 500, max_health: 1_000, properties: %{}, alive?: true}
      rows = Enum.filter(Store.get_spell4_effects(spell.id), &(&1.effectType in [1, 26] and AuraEffects.periodic?(&1)))
      assert rows != []

      for effect <- rows do
        effect = Map.drop(effect, [:prerequisiteIdTargetApply, :prerequisiteIdCasterPersistence])
        target = %{unit: unit, effects: []}
        {[listed], actions, _} = AuraEffects.apply(effect, 7, target, 0, spell, unit, {[target], [], []})
        assert [{:apply_aura, 1, _}] = actions
        assert listed.effects == [], "the Go would list row #{effect.id}"
      end
    end
  end

  defp started(spell) do
    receive do
      {:sent, @id, :server_spell_start, bin} ->
        start = SpellPacketDecode.start(bin)
        if start.spell4_id == spell, do: start.server_unique_id, else: started(spell)

      {:sent, @id, :server_spell_confirm_cast, bin} ->
        SpellPacketDecode.confirm(bin).server_unique_id
    after
      30_000 -> flunk("the cast of #{spell} never started")
    end
  end

  defp next(opcode, cast_id) do
    receive do
      {:sent, @id, ^opcode, <<^cast_id::little-32, _::binary>> = bin} -> bin
    after
      30_000 -> flunk("no #{opcode} for cast #{cast_id}")
    end
  end

  # What ends the cast on the client, in order, up to its Finish.
  defp ends(cast_id) do
    receive do
      {:sent, @id, :server_spell_finish, <<^cast_id::little-32>>} ->
        [:server_spell_finish]

      {:sent, @id, opcode, bin}
      when opcode in [:server_spell_buff_remove, :server_spell_buff_remove_single] ->
        if match?(<<^cast_id::little-32, _::binary>>, bin),
          do: [opcode | ends(cast_id)],
          else: ends(cast_id)

      {:sent, @id, _, _} ->
        ends(cast_id)
    after
      30_000 -> flunk("the cast #{cast_id} never finished")
    end
  end
end
