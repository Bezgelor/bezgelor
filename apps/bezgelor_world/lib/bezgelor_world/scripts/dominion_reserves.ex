defmodule BezgelorWorld.Scripts.DominionReserves do
  @moduledoc """
  "Dominion Reserves" (Quest2 6440, Auroria): Target Projection Creator (Spell4 33665), the one spell on the bar of
  the quest's projectionbot (`BezgelorWorld.Quest.RemoteProbes`). Its RavelSignal is retail's quest script; what it did
  is read from a recording of the quest:

    * the cast counts for the soldier it is aimed at, when their step is open;
    * 2.3 s later a hologram of them stands a few metres to their side (the client's own copy of each, "... Projection
      Clone"), and both say a line, in bubbles only;
    * the story panel reports the Corporal's and the Medic's copy 8.7 s after the cast, the Defenders' with the third;
    * 2.6 s after the last one the connection ends: the player is on foot beside the supply again, with a panel.

  docs/design/designed-values.md, "Projectionbots (6346, 6440)".
  """
  use BezgelorWorld.Script, spell: 33_665

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.{QuestLog, RemoteProbes}
  alias BezgelorWorld.Script.Context

  @quest 6440
  # The soldier => the step they are for (its index), their copy, what each says and the panel's report.
  @copies %{
    29_056 => %{
      step: 1,
      copy: 29_398,
      model_says: [251_095],
      copy_says: [251_061],
      report: 251_087
    },
    29_057 => %{
      step: 2,
      copy: 29_400,
      model_says: [251_120],
      copy_says: [251_119],
      report: 251_133
    },
    29_058 => %{
      step: 3,
      copy: 29_401,
      model_says: [251_205, 251_208],
      copy_says: [251_204, 251_206, 251_207],
      report: nil
    }
  }
  @all_defenders 251_450
  @terminating 255_368

  @appears_ms 2_300
  @speaks_ms 700
  @report_ms 8_700
  @ends_ms 2_600
  # How long a copy stands (the recording leaves each before it goes; the longest is seen for 15 s) and how far off.
  @stands_ms 20_000
  @offset_m 4.0

  @doc "The soldier the projection spell uses for this objective, if any."
  def projection_target(%{quest_id: @quest, id: id}) do
    {:ok, quest} = BezgelorWorld.Quest.Info.get(@quest)

    Enum.find_value(@copies, fn {soldier, %{step: step}} ->
      if match?(%{id: ^id}, Enum.at(quest.objectives, step)), do: soldier
    end)
  end

  def projection_target(_objective), do: nil

  @impl true
  def on_cast(player, _spell, hit, ctx) do
    with %{guid: unit, creature_id: source} <- Enum.find_value(hit, &soldier(ctx, &1)),
         true <-
           QuestLog.objective_active?(
             Context.quest_log(ctx, player),
             @quest,
             @copies[source].step
           ),
         false <- Context.spawned(ctx, {:projection, player, unit}) != [] do
      report = @copies[source].report
      ride = Context.mount_guid(ctx, player, RemoteProbes.for_quest(@quest))

      # Whether that was the last one is seen once the use has counted.
      [
        {:use_unit, player, unit},
        {:timer, {:counted, player}, 1, ride},
        {:timer, {:appear, player, unit}, @appears_ms}
        | if(report, do: [{:timer, {:report, player, source}, @report_ms, report}], else: [])
      ]
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer({:appear, player, unit}, _data, ctx) do
    with %{creature_id: source, position: {x, y, z}, rotation: {yaw, _, _}} <- soldier(ctx, unit) do
      tag = {:projection, player, unit}
      beside = {x + :math.cos(yaw) * @offset_m, y, z - :math.sin(yaw) * @offset_m}

      [
        {:spawn, @copies[source].copy, beside, tag: tag, yaw: yaw, ground: true},
        {:set_flags, {:spawned, tag},
         %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
        {:timer, {:speak, player, unit}, @speaks_ms},
        {:timer, {:gone, tag}, @stands_ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer({:speak, player, unit}, _data, ctx) do
    case soldier(ctx, unit) do
      %{creature_id: source} ->
        %{model_says: model, copy_says: copy} = @copies[source]

        [
          {:say, unit, {:line, Enum.random(model)}},
          {:say, {:spawned, {:projection, player, unit}}, {:line, Enum.random(copy)}}
        ]

      _ ->
        :ok
    end
  end

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer({:report, player, _source}, text, _ctx), do: [panel(player, text)]

  def on_timer({:end, player}, ride, ctx) do
    if is_integer(ride) and
         Context.mount_guid(ctx, player, RemoteProbes.for_quest(@quest)) == ride,
       do: [{:dismount, player}, panel(player, @terminating)],
       else: :ok
  end

  def on_timer({:counted, player}, ride, ctx) do
    if Context.quest_state(ctx, player, @quest) == QuestLog.state(:achieved),
      do: [panel(player, @all_defenders), {:timer, {:end, player}, @ends_ms, ride}],
      else: :ok
  end

  defp soldier(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{creature_id: id} = creature when is_map_key(@copies, id) -> creature
      _ -> nil
    end
  end

  defp panel(player, text),
    do: {:packet, player, ServerStoryPanelCustomShow.new(:default, text, duration_ms: 5_000)}
end
