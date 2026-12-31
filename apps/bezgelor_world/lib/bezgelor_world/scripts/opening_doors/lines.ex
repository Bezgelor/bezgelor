defmodule BezgelorWorld.Scripts.OpeningDoors.Lines do
  @moduledoc """
  What the units of Exo-Lab Prime and Exo-Lab X39 say: [NPC Say] with a bubble, for one player at a time. In Exo-Lab
  Prime the players of a group share the units, each at a step of their own; in Exo-Lab X39 they share the run, and
  `Scripts.TheStrain` says a line to each of them.
  """

  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerEntityStandState
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Script.Context

  @npc_say 20
  @tag ~r/\$\(self\.visual=(\d+)[\d,]*\)/i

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

  @doc "The line of a figure that only a scene has: `unit_id` in that scene, under the name of LocalizedText `name`."
  @spec spoken(non_neg_integer(), pos_integer(), pos_integer()) :: %ServerChat{}
  def spoken(unit_id, name, text_id) do
    {:ok, text} = BezgelorData.get_text(text_id)

    %ServerChat{
      channel_type: @npc_say,
      from_name: said_by(name) || "",
      text: plain(text, ""),
      unit_id: unit_id
    }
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

  @doc "A text as the chat shows it: without the token that names the gesture, and with the player's name in it."
  @spec plain(String.t(), String.t()) :: String.t()
  def plain(text, name),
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
