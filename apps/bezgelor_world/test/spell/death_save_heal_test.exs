defmodule BezgelorWorld.Spell.DeathSaveHealTest do
  @moduledoc """
  The health a death save gives (DelayDeath, Spell4Effects type 121, casts a spell on the player it kept alive) is told
  as a heal of that spell with the amount restored. A Heal row's amount is in the ServerSpellGo or, for a tick, in a
  heal entry (CombatLogHeal). A VitalModifier row (type 1) had neither, so To the Pain's half of the maximum health and
  the 30 % of quest 6341's Flame of Faith rose untold. Retail logged To the Pain's as a heal of spell 41133.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @delay_death 121
  @heal_entry 12
  @multi_heal_entry 13
  @delay_death_entry 10
  @max 10_000

  # One tick of regeneration at this maximum, and how long a rescue is watched after its first heal.
  @regeneration 50
  @settle_ms 700

  # The spells with a DelayDeath row that keeps its holder alive (modes 0 and 1) and gives health by a Heal row.
  @heal_saves [
    {41_079, 5, "Last Stand (Stalker)"},
    {76_529, 5, "Last Stand of the Levian Bay adventure"},
    {43_203, 2, "Grit (Engineer)"},
    {49_737, 7, "Astral Infusion, Tier 8 (Spellslinger)"},
    {54_725, 7, "Astral Infusion, Tier 8, surged (Spellslinger)"},
    {60_177, 4, "Mending Probes, Tier 8 (Medic)"},
    {61_172, 7, "the Spellslinger's Utility AMP 61172"}
  ]

  setup do
    {zone, _world_id} = start_zone()
    {:ok, zone: zone}
  end

  # A player who holds the DelayDeath of `spell4_id`, as its row says, without the row's Prerequisite; `changes`
  # replaces fields of it.
  defp holder({world_id, instance} = zone, id, class, spell4_id, changes) do
    guid = enter_player(zone, id, class: class, level: 50, health: @max)
    row = Enum.find(Store.get_spell4_effects(spell4_id), &(&1.effectType == @delay_death))

    aura = %{
      delay_death:
        Map.merge(
          %{
            mode: 0,
            spell4_id: row.dataBits01,
            hold_ms: Map.get(row, :dataBits02, 0),
            prerequisite: 0
          },
          changes
        ),
      caster_guid: guid,
      spell4_id: spell4_id,
      cast_id: 1,
      cast_key: {guid, 1},
      effect_id: 1,
      effect_unique_id: System.unique_integer([:positive]),
      type: 0,
      duration: 0
    }

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      put_in(state.player_info[guid][:auras], %{{1, 1} => aura})
    end)

    {guid, row.dataBits01}
  end

  defp uint32s(r, n) do
    Enum.map_reduce(1..n//1, r, fn _, r ->
      {:ok, value, r} = PacketReader.read_uint32(r)
      {value, r}
    end)
  end

  defp entry_type(bin) do
    {:ok, type, _} = bin |> PacketReader.new() |> PacketReader.read_bits(6)
    type
  end

  # What the client was told, in order: `{:health, n}`, `:death_delayed` and each heal, `{:heal, h}` for an entry and
  # `{:go_heal, amount}` for a Heal row's result in a ServerSpellGo or, for one that flies, in its announce. A
  # Multi-Heal's extra heal is `{:multi_heal, amount}`.
  defp told(packets) do
    Enum.flat_map(packets, fn
      {:server_player_health_update, bin} ->
        {[_unit, health], _} = bin |> PacketReader.new() |> uint32s(2)
        [{:health, health}]

      {:server_combat_log, bin} ->
        case entry_type(bin) do
          @heal_entry -> [heal(bin)]
          @multi_heal_entry -> [{:multi_heal, multi_heal(bin)}]
          @delay_death_entry -> [:death_delayed]
          _ -> []
        end

      {:server_spell_go, bin} ->
        for t <- SpellPacketDecode.go(bin).targets,
            %{damage: %{} = d} <- t.effects,
            do: {:go_heal, d.adjusted}

      {:server_spell_effect_result_announce, bin} ->
        for d <- SpellPacketDecode.effect_result_announce(bin).results,
            do: {:go_heal, d.adjusted_damage}

      _ ->
        []
    end)
  end

  defp heal(bin) do
    {:ok, @heal_entry, r} = bin |> PacketReader.new() |> PacketReader.read_bits(6)
    {[amount, overheal, _absorption], r} = uint32s(r, 3)
    {:ok, type, r} = PacketReader.read_bits(r, 8)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, target, r} = PacketReader.read_uint32(r)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, result, _} = PacketReader.read_bits(r, 4)

    {:heal,
     %{
       amount: amount,
       overheal: overheal,
       type: type,
       caster: caster,
       target: target,
       spell4_id: spell4_id,
       result: result
     }}
  end

  defp multi_heal(bin) do
    {:ok, @multi_heal_entry, r} = bin |> PacketReader.new() |> PacketReader.read_bits(6)
    {:ok, amount, _} = PacketReader.read_uint32(r)
    amount
  end

  # The first crowd-control row of a run reads the whole creature table (`AuraEffects.activate_spells/0`, which a server
  # does at start-up): slow on a busy machine.
  defp told_until(id, done?, acc \\ []) do
    receive do
      {:sent, ^id, opcode, bin} ->
        acc = acc ++ told([{opcode, bin}])
        if done?.(acc), do: acc, else: told_until(id, done?, acc)
    after
      60_000 -> flunk("nothing more came after #{inspect(acc)}")
    end
  end

  defp healths(told), do: for({:health, h} <- told, do: h)
  defp entries(told), do: for({:heal, h} <- told, do: h)

  # Killed, and what the client was told until `done?` and for `@settle_ms` after it, so that a second heal is seen.
  defp rescued(zone, id, class, spell4_id, done?, changes \\ %{}) do
    {guid, cast} = holder(zone, id, class, spell4_id, changes)
    flush_sent()
    Instance.death_admin(zone, guid, :kill)
    told = told_until(id, done?)
    {guid, cast, told ++ told(collect(@settle_ms, id))}
  end

  # Every heal that was told raised the health once by its amount, and nothing but regeneration raised it untold.
  defp assert_told_once(told) do
    # (the watch can end between a heal and its health)
    told =
      told |> Enum.reverse() |> Enum.drop_while(&(not match?({:health, _}, &1))) |> Enum.reverse()

    [{:health, 1} | _] = updates = Enum.filter(told, &match?({:health, _}, &1))

    amounts =
      Enum.flat_map(told, fn
        {:heal, h} -> [h.amount]
        {kind, amount} when kind in [:go_heal, :multi_heal] -> [amount]
        _ -> []
      end)

    risen = List.last(healths(told)) - 1
    ticks = length(updates) - 1 - length(amounts)

    assert risen == Enum.sum(amounts) + ticks * @regeneration,
           "the heals told do not add up to the health gained (#{risen}): #{inspect(told)}"
  end

  # (a tick of regeneration, 50, can come before the rescue's own health)
  defp back_up?(told), do: Enum.any?(healths(told), &(&1 > 5_000))

  defp heal_told?(told),
    do: Enum.any?(told, &match?({kind, _} when kind in [:heal, :go_heal], &1))

  test "To the Pain: half of the maximum health, once, told as a heal of 41133 after the death-delayed entry",
       ctx do
    enter_player(ctx.zone, 4, class: 1, level: 50, health: @max)
    {guid, 41_133, told} = rescued(ctx.zone, 1, 1, 59_176, &back_up?/1)

    entry = %{
      amount: 5_000,
      overheal: 0,
      type: 10,
      caster: guid,
      target: guid,
      spell4_id: 41_133,
      result: 2
    }

    assert [:death_delayed, {:health, 1} | _] = told

    {before, [{:heal, ^entry}, {:health, now} | _]} =
      Enum.split_while(told, &(not match?({:heal, _}, &1)))

    assert now == List.last(healths(before)) + 5_000
    assert entries(told) == [entry]

    rises =
      for [a, b] <- Enum.chunk_every(healths(told), 2, 1, :discard), b - a > 1_000, do: b - a

    assert rises == [5_000], "the health was raised by #{inspect(rises)}, not once by 5000"

    # Another player near is told the same.
    assert entries(told(collect(200, 4))) == [entry], "the player near was not told the heal once"
  end

  # Mode 2 is an on-death effect: its holder dies after the hold, so what its spell gives is no rescue. (No on-death
  # row of the client's casts 41133: the mode is changed here.)
  test "the same spell cast by an on-death effect (mode 2) sends no heal entry", ctx do
    {_guid, 41_133, told} =
      rescued(ctx.zone, 5, 1, 59_176, &back_up?/1, %{mode: 2, hold_ms: 5_000})

    assert :death_delayed in told
    assert entries(told) == [], "an on-death effect was told as a rescue"
  end

  # Its Heal row (95109, with a hit's spread) nearly fills the health in the same execution, so most of the 30% is over
  # the maximum here.
  test "Flame of Faith: 30% of the maximum health, told as a heal of 42084", ctx do
    {guid, 42_084, told} = rescued(ctx.zone, 2, 1, 46_212, &(entries(&1) != []))
    before = Enum.take_while(told, &(not match?({:heal, _}, &1)))
    missing = @max - List.last(healths(before))
    over = 3_000 - missing

    assert [%{target: ^guid, spell4_id: 42_084, amount: ^missing, overheal: ^over}] =
             entries(told)

    assert {:health, 1} in told and :death_delayed in told
  end

  # The rule is a death save's: another cast of such a row stays as it was.
  test "the row in a cast that no death save made sends no heal entry", ctx do
    guid = enter_player(ctx.zone, 3, class: 1, level: 50, health: @max)
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &put_in(&1.entities[guid].health, 100)
    )

    flush_sent()
    cast(ctx.zone, guid, {:spell4, 41_133}, guid)
    told = told_until(3, fn told -> Enum.any?(healths(told), &(&1 >= 5_100)) end)
    assert entries(told) == []
  end

  # They told it before: a rescue by a Heal row needs no entry of its own.
  for {{spell4_id, class, name}, i} <- Enum.with_index(@heal_saves, 10) do
    test "#{name}: its Heal row tells the health of the rescue once", ctx do
      {_guid, _cast, told} =
        rescued(ctx.zone, unquote(i), unquote(class), unquote(spell4_id), &heal_told?/1)

      assert [:death_delayed, {:health, 1} | _] = told
      assert_told_once(told)
    end
  end
end
