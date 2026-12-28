defmodule BezgelorWorld.Scripts.OpeningDoors.Lines do
  @moduledoc """
  What the units of Exo-Lab Prime say: [NPC Say] with a bubble, for the one player whose step it is. The players of a
  group share the units, each at a step of their own.
  """

  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerEntityStandState
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Script.Context

  @npc_say 20
  @tag ~r/\$\(self\.visual=(\d+)[\d,]*\)/

  @doc """
  `who` (`{:spawned, tag}`, `{:creature_id, id}` or a unit) says LocalizedText `id` to the player. The text's
  `$(self.visual=131)` is the speaker's gesture and played as such. `name`: a LocalizedText to speak under.
  """
  def say(ctx, guid, who, id, name \\ nil) do
    with unit when unit != nil <- unit(ctx, who),
         %{} = player <- Context.player(ctx, guid),
         {:ok, text} <- BezgelorData.get_text(id) do
      line = %ServerChat{
        channel_type: @npc_say,
        from_name: said_by(name) || unit.name || "",
        text: plain(text, player.name),
        unit_id: unit.guid
      }

      [{:packet, guid, line} | gesture(guid, text, unit.guid)]
    else
      _ -> []
    end
  end

  @doc "A unit's look for this player alone (a StandState of its model)."
  def look(ctx, guid, creature_id, state) do
    for unit <- Context.creatures(ctx, creature_id),
        do: {:packet, guid, %ServerEntityStandState{unit_id: unit.guid, stand_state: state}}
  end

  defp unit(ctx, {:spawned, tag}),
    do: ctx |> Context.spawned(tag) |> List.first() |> then(&unit(ctx, &1))

  defp unit(ctx, {:creature_id, id}), do: ctx |> Context.creatures(id) |> List.first()
  defp unit(ctx, guid) when is_integer(guid), do: Context.creature(ctx, guid)
  defp unit(_ctx, nil), do: nil

  defp said_by(nil), do: nil

  defp said_by(id) do
    case BezgelorData.get_text(id) do
      {:ok, name} -> name
      _ -> nil
    end
  end

  defp plain(text, name),
    do: @tag |> Regex.replace(text, "") |> String.replace("$(player.name)", name) |> String.trim()

  # The script action `:visual_effect` as private packets: its batch of frames ends the one another player's client is
  # running, the beams between Drusera and the Avatar.
  defp gesture(guid, text, unit) do
    case Regex.run(@tag, text) do
      [_, id] ->
        batch = %World.ServerCinematicNotify{delay: 4_000}

        effect = %World.ServerCinematicVisualEffectAdd{
          unit_id: unit,
          visual_effect_unique_id: Cinematic.next_id(),
          visual_effect_id: String.to_integer(id)
        }

        for packet <- [batch, effect, batch, %World.ServerCinematicComplete{}],
            do: {:packet, guid, packet}

      _ ->
        []
    end
  end
end
