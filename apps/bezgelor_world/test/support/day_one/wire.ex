defmodule BezgelorWorld.DayOne.Wire do
  @moduledoc """
  The client messages the day-one bot sends (`BezgelorProtocol.ClientMessages`), and
  the few server messages it reads.
  """

  import Bitwise

  alias BezgelorProtocol.PacketReader

  # -- client messages --------------------------------------------------------------
  # Written by BezgelorProtocol.ClientMessages, which the server's bots use too.

  for {name, arity} <- BezgelorProtocol.ClientMessages.__info__(:functions) do
    args = Macro.generate_arguments(arity, __MODULE__)
    defdelegate unquote(name)(unquote_splicing(args)), to: BezgelorProtocol.ClientMessages
  end

  # -- server messages ----------------------------------------------------------------

  @doc "ServerCharacterCreate: CharacterId u64, WorldId u32, Result 3 (3 = CreateOk)."
  def character_created(<<id::little-64, world::little-32, rest::bits>>) do
    <<result_bits::8, _::bits>> = <<rest::bits, 0::8>>
    {id, world, result_bits &&& 0x7}
  end

  @doc "ServerQuestStateChange: QuestId 15, State u32 -> {quest, state}."
  def quest_state(data) do
    {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, _} = PacketReader.read_uint32(r)
    {quest, state}
  end

  @doc "ServerQuestObjectiveUpdate: QuestId 15, ObjectiveIndex u32, Completed u32."
  def objective_update(data) do
    {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    {quest, index, completed}
  end

  @doc "ServerExperienceGained -> {total gained, rest bonus, ExpReason}."
  def experience(data) do
    r = PacketReader.new(data)
    {:ok, total, r} = PacketReader.read_uint32(r)
    {:ok, rest, r} = PacketReader.read_uint32(r)
    {:ok, _signature, r} = PacketReader.read_uint32(r)
    {:ok, reason, _} = PacketReader.read_uint32(r)
    {total, rest, reason}
  end

  @doc "ServerEntityDeathState: UnitId u32 first."
  def death_unit(<<unit::little-32, _::bits>>), do: unit

  @doc "ServerEntityDestroy: UnitId u32 first."
  def destroyed_unit(<<unit::little-32, _::bits>>), do: unit

  @doc "ServerLootNotify -> {owner, [%{id, type, item_id, amount, can_loot}]}."
  def loot_notify(data) do
    r = PacketReader.new(data)
    {:ok, owner, r} = PacketReader.read_bits(r, 32)
    {:ok, _parent, r} = PacketReader.read_bits(r, 32)
    {:ok, _explosion, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {items, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 32)
        {:ok, type, r} = PacketReader.read_bits(r, 32)
        {:ok, item_id, r} = PacketReader.read_bits(r, 32)
        {:ok, amount, r} = PacketReader.read_bits(r, 32)
        {:ok, can_loot, r} = PacketReader.read_bits(r, 1)
        {:ok, _requires_roll, r} = PacketReader.read_bits(r, 1)
        {:ok, _flags, r} = PacketReader.read_bits(r, 2)
        {:ok, _rest, r} = PacketReader.read_bits(r, 32 + 64 + 32 + 32)
        {:ok, masters, r} = PacketReader.read_bits(r, 32)
        r = if masters > 0, do: elem(PacketReader.read_bits(r, 78 * masters), 2), else: r
        {%{id: id, type: type, item_id: item_id, amount: amount, can_loot: can_loot == 1}, r}
      end)

    {owner, items}
  end

  @doc "ServerCastResult / ServerSpellStart client cast id (u32 first)."
  def cast_id(<<id::little-32, _::bits>>), do: id

  @doc """
  ServerSpellGo -> {server cast id, the unit ids it hit}: server_unique_id u32, ignore_cooldown 1,
  primary destination (3 floats), then count(8) TargetInfo (`BezgelorProtocol.Packets.World.SpellTargetInfo`:
  unit u32, ndx 8, flags 8, instance count 16, combat result 4, count(8) EffectInfo of spell effect 19,
  unique id u32, delay u32, time remaining u32, info type 2, then a SpellEffectResult when the type is 1,
  else one bit). Units after an effect result with additional results (the server writes none) are not
  read: the list holds the units up to there.
  """
  def spell_go(data) do
    with {:ok, server_id, r} <- PacketReader.read_uint32(PacketReader.new(data)),
         {:ok, _cooldown_and_destination, r} <- PacketReader.read_bits(r, 1 + 96),
         {:ok, count, r} <- PacketReader.read_bits(r, 8) do
      {server_id, read_targets(r, count, [])}
    else
      _ -> {nil, []}
    end
  end

  defp read_targets(_r, 0, acc), do: Enum.reverse(acc)

  defp read_targets(r, n, acc) do
    with {:ok, unit, r} <- PacketReader.read_uint32(r),
         {:ok, _ndx_flags_instances_result, r} <- PacketReader.read_bits(r, 8 + 8 + 16 + 4),
         {:ok, effects, r} <- PacketReader.read_bits(r, 8) do
      case skip_effects(r, effects) do
        {:ok, r} -> read_targets(r, n - 1, [unit | acc])
        _ -> Enum.reverse([unit | acc])
      end
    else
      _ -> Enum.reverse(acc)
    end
  end

  defp skip_effects(r, 0), do: {:ok, r}

  defp skip_effects(r, n) do
    with {:ok, _ids_and_times, r} <- PacketReader.read_bits(r, 19 + 32 + 32 + 32),
         {:ok, info_type, r} <- PacketReader.read_bits(r, 2),
         {:ok, r} <- skip_effect_info(r, info_type) do
      skip_effects(r, n - 1)
    end
  end

  # SpellEffectResult: seven u32 amounts, killed 1, combat result 4, damage type 3, count(8) more.
  defp skip_effect_info(r, 1) do
    with {:ok, _amounts, r} <- PacketReader.read_bits(r, 7 * 32 + 1 + 4 + 3),
         {:ok, 0, r} <- PacketReader.read_bits(r, 8) do
      {:ok, r}
    else
      _ -> :error
    end
  end

  defp skip_effect_info(r, _type) do
    with {:ok, _bit, r} <- PacketReader.read_bits(r, 1), do: {:ok, r}
  end

  @doc "ServerActionSet: Spec 3, Unlocked 2, Result 6, count 6, slots (Type 4, Location 9, Index u32, Object u32); abilities are Type 4."
  def action_set(data) do
    r = PacketReader.new(data)
    {:ok, spec, r} = PacketReader.read_bits(r, 3)
    {:ok, unlocked, r} = PacketReader.read_bits(r, 2)
    {:ok, result, r} = PacketReader.read_bits(r, 6)
    {:ok, count, r} = PacketReader.read_bits(r, 6)

    {slots, _} =
      Enum.map_reduce(0..(count - 1)//1, r, fn slot, r ->
        {:ok, type, r} = PacketReader.read_bits(r, 4)
        {:ok, _location, r} = PacketReader.read_bits(r, 9)
        {:ok, _index, r} = PacketReader.read_uint32(r)
        {:ok, object, r} = PacketReader.read_uint32(r)
        {{slot, type, object}, r}
      end)

    %{spec: spec, unlocked: unlocked, result: result, abilities: for({slot, 4, id} <- slots, id != 0, do: {slot, id})}
  end

  @doc "ServerChat text (the system replies to GM commands), best effort."
  def chat_text(data) do
    # ServerChat: channel(14), chat id(64), GM(1), self(1), auto(1), sender's realm(14) and id(64),
    # name (wide string), realm (wide string), presence(3), text (wide string) ...
    try do
      r = PacketReader.new(data)
      {:ok, _channel, r} = PacketReader.read_bits(r, 14)
      {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
      {:ok, _flags, r} = PacketReader.read_bits(r, 3)
      {:ok, _from_realm, r} = PacketReader.read_bits(r, 14)
      {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
      {:ok, _from, r} = PacketReader.read_wide_string(r)
      {:ok, _realm, r} = PacketReader.read_wide_string(r)
      {:ok, _presence, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _} = PacketReader.read_wide_string(r)
      text
    rescue
      _ -> nil
    catch
      _, _ -> nil
    end
  end
end
