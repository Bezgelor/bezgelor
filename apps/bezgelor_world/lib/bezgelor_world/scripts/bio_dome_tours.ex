defmodule BezgelorWorld.Scripts.BioDomeTours do
  @moduledoc """
  "Touring Bio-Dome 3" (Quest2 8787, Exile, and 8788, Dominion) and "Touring Bio-Dome 4" (8789, 8790) on Farside, GitHub
  #4434: "Take the tour" on an observation platform. As recordings of the retail quests show it
  ([8788 and 8790](https://www.youtube.com/watch?v=bt0WaOUo8I8), [8790](https://www.youtube.com/watch?v=Zx1CipDk2UY),
  [8789](https://www.youtube.com/watch?v=vj4W0_Z50KA)); docs/design/designed-values.md, "The tours of the Bio-Domes".

    * **The panel asks**, and a yes brings a platform of the player's own at the start of its flight round the dome
      (`vehicle_routes.json`). No platform stands on the panel, and saying yes counts nothing.
    * **The Caretaker calls** as the platform passes the numbered nodes of its Spline2 (Spline2Node `eventId`). The client
      has each call's answer by the player's companion, and shows it only while the step is open.
    * **The step counts at the node numbered 1**, the last of them, 1.8 to 4.5 s before the platform is at the ledge and gone.

  The tour is for everybody of the panel's side, with or without the quest: the client asks for no more (Prerequisite 30785
  and Prerequisite 30786), and the calls have no condition of their own.

  8787 has no known recording: its calls and its step are derived from 8788's, whose route has the same numbered nodes.
  """
  # (8788's step is written as a sum: tools/idle_wander takes the numbers in a script for creatures, and that one is also an
  # animal's of Ellevar, which would walk no more.)
  use BezgelorWorld.Script, map: [1421], objectives: [15_751, 15_757 - 1, 15_757, 15_758]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.VehicleRoutes

  # The node at which the step counts.
  @step_node 1

  # {the numbered node, the CommunicatorMessages row}: what both sides hear, and below what each side has its own row for.
  @dome_3 %{3 => 4525, 4 => 4526, 5 => 4527, 7 => 4529}
  @dome_4 %{2 => 4532, 3 => 4534, 5 => 4536, 6 => 4537, 8 => 4538}

  @tours [
    %{
      quest: 8787,
      step: 15_751,
      panel: 45_490,
      question: 44_552,
      platform: 45_469,
      calls: Map.merge(@dome_3, %{2 => 4524, 6 => 4528})
    },
    %{
      quest: 8788,
      step: 15_757 - 1,
      panel: 45_644,
      question: 44_552,
      platform: 45_642,
      calls: Map.merge(@dome_3, %{2 => 4543, 6 => 4546})
    },
    %{
      quest: 8789,
      step: 15_757,
      panel: 45_652,
      question: 44_622,
      platform: 45_649,
      calls: Map.merge(@dome_4, %{4 => 4535, 7 => 4533})
    },
    %{
      quest: 8790,
      step: 15_758,
      panel: 45_651,
      question: 44_622,
      platform: 45_650,
      calls: Map.merge(@dome_4, %{4 => 4551, 7 => 4552})
    }
  ]
  @questions [44_552, 44_622]

  @impl true
  def on_interaction_answer(player, question, :succeeded, ctx) when question in @questions do
    with nil <- Context.riding(ctx, player),
         %{panel: panel} = tour <- asked(ctx, player, question),
         do: [{:ride_from, player, {:creature_id, panel}} | nodes(player, tour)],
         else: (_ -> :ok)
  end

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  # All of a ride's timers are set at its start. One that outlives its ride (its player has logged out, or left the zone)
  # finds them on no platform of that tour; a new ride sets them anew. The step counts for who has the quest accepted.
  @impl true
  def on_timer({:tour, player, _node}, {quest, call}, ctx) do
    tour = Enum.find(@tours, &(&1.quest == quest))

    cond do
      Context.riding(ctx, player) != tour.platform -> :ok
      call -> [{:talking_head, player, call}]
      true -> [{:advance_objective, player, tour.step, 1}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp nodes(player, tour) do
    for {node, ms} <- VehicleRoutes.numbered_events(tour.platform),
        node == @step_node or is_map_key(tour.calls, node),
        do: {:timer, {:tour, player, node}, ms, {tour.quest, tour.calls[node]}}
  end

  # One question is asked by two panels, one of each side, a thousand metres apart: the nearer one asked.
  defp asked(ctx, player, question) do
    with %{position: at} <- Context.player(ctx, player) do
      for(
        %{question: ^question} = tour <- @tours,
        %{position: panel} <- Context.creatures(ctx, tour.panel),
        do: {Context.distance(panel, at), tour}
      )
      |> Enum.min_by(&elem(&1, 0), fn -> {nil, nil} end)
      |> elem(1)
    end
  end
end
