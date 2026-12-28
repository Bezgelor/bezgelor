defmodule BezgelorWorld.Zone.TremorRidgeCages do
  @moduledoc """
  The captives in Algoroc's Marauder Cages (quest 4520). The regular cages and
  Rustics share a captured checklist index and position. The separate cage and
  Ellie Tashmore share a position and default to bit 0 on objective 7381.

  The client already opens a cage when its checklist bit is set or the quest
  is achieved or completed (animation priority 0, prerequisites 29775 and
  30008). The server keeps the prop visible and plays the captive's escape only
  for the player whose progress opened it.
  """

  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Quest.{Info, QuestLog}

  @world 51
  @quest 4520
  @rustics [13_413, 16_688, 16_689, 16_936]
  @cages %{13_677 => 2, 20_263 => 3}
  @run_speed 5.0
  @run_distance 7.0

  def index(@world, %{creatures: creatures}) do
    for {guid, %{entity: %{creature_id: id}, spawn_def: spawn}} <- creatures,
        key = captive_key(id, spawn),
        into: %{},
        do: {key, guid}
  end

  def index(_, _), do: %{}

  defp captive_key(id, %{quest_checklist_idx: bit}) when id in @rustics and bit in 0..13,
    do: {2, bit}

  defp captive_key(20_264, _spawn), do: {3, 0}
  defp captive_key(_, _), do: nil

  def cage?(@world, id), do: Map.has_key?(@cages, id)
  def cage?(_, _), do: false

  def checked?(log, cage, bit), do: bit_set?(quest(log), @cages[cage], bit)

  def captive(index, cage, bit), do: Map.get(index, {@cages[cage], bit})

  def hidden(index, log, escapes) do
    entry = quest(log)
    done? = match?(%{state: state} when state in [2, 3], entry)

    for {{objective, bit}, guid} <- index,
        done? or bit_set?(entry, objective, bit),
        not Map.has_key?(escapes, guid),
        into: MapSet.new(),
        do: guid
  end

  def escape(guid, {x, y, z} = from, {yaw, _, _}) do
    to = {x - @run_distance * :math.sin(yaw), y, z - @run_distance * :math.cos(yaw)}
    commands = CreatureMovement.path_commands([from, to], @run_speed)
    {CreatureMovement.encode(guid, commands), round(1_000 * @run_distance / @run_speed) + 200}
  end

  defp quest(%QuestLog{quests: quests}), do: quests[@quest]
  defp quest(_), do: nil

  # The bit as the client is sent it (`QuestLog.checklist_bit?/4`): the cage opens by the same one.
  defp bit_set?(%{state: state} = entry, index, bit)
       when state in [1, 2, 3] and is_integer(index) and is_integer(bit) and bit in 0..31 do
    with {:ok, info} <- Info.get(@quest),
         %{} = objective <- Enum.at(info.objectives, index) do
      QuestLog.checklist_bit?(entry, objective, index, bit)
    else
      _ -> false
    end
  end

  defp bit_set?(_, _, _), do: false
end
