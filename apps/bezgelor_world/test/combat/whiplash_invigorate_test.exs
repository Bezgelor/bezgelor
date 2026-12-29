defmodule BezgelorWorld.Combat.WhiplashInvigorateTest do
  @moduledoc """
  Tier 8 Whiplash (Spell4 59941) casts Invigorate (70831) on its Stalker: "Regenerating
  $(eff=181092.data02rawint) Suit Power every $(eff=181092.ticktimems)s per stack" (text 574709),
  "Stacks $(spell=70831.sc) times" (text 510457; stack group 1537, cap 2). GitHub #2911.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @position {1000.0, 10.0, 1000.0}
  @whiplash 23_500
  @invigorate 70_831
  @row 181_092
  @spell_power_buff 82_399
  @suit_power 8
  # Suit Power's number in ServerEntityStatUpdateFloat.
  @suit_power_stat 5
  @guid 1

  test "each Invigorate stack adds its Suit Power to the tick, up to the stack group's cap" do
    assert %{cap: 2} = Auras.rule(@invigorate)

    assert [%{id: @row, dataBits00: @suit_power, dataBits01: 1, tickTime: 1_000}] =
             Store.get_spell4_effects(@invigorate)

    one = apply_invigorate(%{}, 1, 0)
    assert {1, [{:modify_vital, @guid, @suit_power, 1}]} = tick(one)

    two = apply_invigorate(one, 2, 500)
    assert {2, [{:modify_vital, @guid, @suit_power, 2}]} = tick(two)

    # A third cast renews the two stacks.
    capped = apply_invigorate(two, 3, 900)
    assert {2, [{:modify_vital, @guid, @suit_power, 2}]} = tick(capped)

    # Once the stacks have run out, the next cast starts again at one.
    again = apply_invigorate(two, 4, 10_000)
    assert {1, [{:modify_vital, @guid, @suit_power, 1}]} = tick(again)
  end

  # Shred's first (59236) and second (59244) hit cast the same Invigorate at Tier 8, so the stacks are theirs too.
  test "Tier 8 Whiplash and both hits of Tier 8 Shred cast Invigorate on the Stalker" do
    for spell4 <- [59_941, 59_236, 59_244] do
      assert Enum.any?(
               Store.get_spell4_effects(spell4),
               &match?(%{effectType: 26, targetFlags: 1, dataBits00: @invigorate}, &1)
             ),
             "Spell4 #{spell4}"
    end
  end

  # "Restoring 1 Spell Power every ..." (text 705379): a cap of 4, and no amount per stack.
  test "a periodic vital row whose text names no amount per stack keeps one application's amount" do
    assert %{cap: 4} = Auras.rule(@spell_power_buff)

    assert [%{id: 216_813, dataBits00: vital, dataBits01: 1}] =
             Store.get_spell4_effects(@spell_power_buff)

    two = %{} |> apply_buff(@spell_power_buff, 1, 0) |> apply_buff(@spell_power_buff, 2, 500)
    assert {2, [{:modify_vital, @guid, ^vital, 1}]} = tick(two)
  end

  test "a dead Stalker gets nothing from two stacks" do
    two = %{} |> apply_invigorate(1, 0) |> apply_invigorate(2, 500)
    assert Caster.periodic_tick(aura(two), %{guid: @guid, alive?: false}) == []
  end

  test "Tier 8 Whiplash pressed twice regenerates 2 Suit Power a tick, pressed once 1" do
    {zone, stalker, target} = stalker_with_whiplash(4_811, 9)

    whiplash(zone, stalker, target, 1)
    eventually(fn -> stacks(zone, stalker) == 1 end)
    gains = gains(zone, stalker)
    assert 1.0 in gains, "one stack: #{inspect(gains)}"
    refute 2.0 in gains, "one stack: #{inspect(gains)}"

    whiplash(zone, stalker, target, 2)
    eventually(fn -> stacks(zone, stalker) == 2 end)
    gains = gains(zone, stalker)
    assert 2.0 in gains, "two stacks: #{inspect(gains)}"
    refute 1.0 in gains, "two stacks: #{inspect(gains)}"
  end

  test "Tier 7 Whiplash gives no Invigorate" do
    {zone, stalker, target} = stalker_with_whiplash(4_812, 8)
    whiplash(zone, stalker, target, 1)
    gains = gains(zone, stalker)
    assert stacks(zone, stalker) == 0
    refute Enum.any?([1.0, 2.0], &(&1 in gains)), inspect(gains)
  end

  defp apply_invigorate(info, cast, now), do: apply_buff(info, @invigorate, cast, now)

  defp apply_buff(info, spell4_id, cast, now) do
    {:ok, spell} = Store.get(:spells, spell4_id)
    [effect] = Store.get_spell4_effects(spell4_id)
    unit = %{guid: @guid}
    target = %{unit: unit, effects: []}

    assert {_, [{:apply_aura, @guid, aura}], []} =
             AuraEffects.apply(effect, cast, target, 0, spell, unit, {[target], [], []})

    {info, _packets, _changes} =
      PlayerAuras.apply(info, @guid, Map.put(aura, :cast_id, cast), now)

    info
  end

  # The newest application: an expired one may wait for its last tick beside it.
  defp aura(info), do: info.auras |> Map.values() |> Enum.max_by(& &1.applied_at)

  defp tick(info) do
    aura = aura(info)
    {aura.stacks, Caster.periodic_tick(aura, %{guid: @guid, alive?: true})}
  end

  defp stalker_with_whiplash(id, rank) do
    {zone, world} = start_zone()
    Persistence.reset(id)
    on_exit(fn -> Persistence.reset(id) end)
    stalker = enter_player(zone, id, class: 5, level: 50, position: @position, health: 1_000_000)

    Instance.spec_request(
      zone,
      stalker,
      {:changes,
       %ClientRequestActionSetChanges{
         actions: [@whiplash],
         action_set_index: 0,
         action_tiers: [{@whiplash, rank}]
       }}
    )

    assert Loadout.tier(zone_state(zone).player_info[stalker].spec, @whiplash) == rank

    target = spawn_creature(world, ahead(@position, 0.0, 3.0), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, target, &Map.put(&1, :auto_attack, false))
    {zone, stalker, target}
  end

  # One press, its slashes landed, and Suit Power back at 0 so that no tick meets the maximum.
  defp whiplash(zone, stalker, target, n) do
    eventually(fn ->
      now = System.monotonic_time(:millisecond)
      caster = zone_state(zone).player_info[stalker].caster
      Enum.all?(caster.global_cooldowns, fn {_channel, deadline} -> deadline <= now end)
    end)

    health = creature(zone, target).entity.health
    cast(zone, stalker, @whiplash, target, n)
    eventually(fn -> creature(zone, target).entity.health < health end)
    eventually(fn -> map_size(zone_state(zone).player_info[stalker].caster.pending) == 0 end)
    Instance.change_vital(zone, stalker, @suit_power, -1_000)
  end

  # The changes of Suit Power the client is told of in the next 2.3 s (two ticks at least).
  defp gains(zone, stalker) do
    zone_state(zone)
    flush_sent()
    before = Instance.spell_state(zone, stalker).vitals[@suit_power]

    told =
      for {:server_entity_stat_update_float, data} <- collect(2_300),
          {:ok, ^stalker, r} <- [PacketReader.read_uint32(PacketReader.new(data))],
          {:ok, @suit_power_stat, r} <- [PacketReader.read_bits(r, 5)],
          {:ok, value, _} <- [PacketReader.read_float32(r)],
          do: value

    for [from, to] <- Enum.chunk_every([before | told], 2, 1, :discard), do: to - from
  end

  defp stacks(zone, stalker) do
    zone_state(zone).player_info[stalker]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find_value(0, &(&1.effect_id == @row && &1.stacks))
  end
end
