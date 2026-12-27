defmodule BezgelorWorld.Scripts.RoseForgotten do
  @moduledoc """
  "A Rose Forgotten" (Quest2 9614 for Exiles, 9615 for the Dominion; The Defile, GitHub #3574): after a recording of the
  Exiles' quest on the live servers (wH6_A-pAxMw, 1:32:12 to 1:40:22). The Dominion's has the same steps, units and places.

  Doctor Rose left a journal in her cryo pod and three more on her way to a cave: each step is done by the journal at its
  own place (`BezgelorWorld.Quest.StepPlaces`), the last of them by the wave defence it starts
  (`BezgelorWorld.Scripts.QuestHoldouts`). Her logs are Datachron calls: the client starts them by itself, but for the wave
  defence's (7132, 7148), which its record sends.

  Between the journals the tracker offers the Holographic Tracking Device (`BezgelorWorld.Quest.Abilities`, one Spell4 for
  each of the four steps, which the client lets the player use in the areas of that step's markers alone). Its RavelSignal went to retail's script. In the
  recording a glowing hologram (63462) appears by the player and runs ahead of them along the way to the next place, for the
  10 s of the device's cooldown. The way is a spline of the client's, one for each step, which no other table names.

  In the cave she speaks (`BezgelorWorld.Scripts.RoseForgotten.Secret`).
  """
  use BezgelorWorld.Script, spell: [73_101, 73_110, 73_111, 73_112]

  alias BezgelorWorld.Script.Context

  @hologram 63_462
  # From the pod to the camp fire, on to the third journal, to the fourth, and to the cave.
  @ways %{73_101 => 20_525, 73_110 => 20_526, 73_111 => 20_528, 73_112 => 20_529}
  # (from the recording: it draws 2 to 5 m ahead of a running player in its 10 s; one runs about 11.4 m/s in the client)
  @speed 12.0
  @life_ms 10_000

  @doc "The spline of the way a use of the device (its Spell4) shows."
  @spec way(pos_integer()) :: pos_integer()
  def way(spell4_id), do: Map.fetch!(@ways, spell4_id)

  @doc "How long the hologram lasts (ms)."
  def life_ms, do: @life_ms

  @impl true
  def on_cast(player, spell4_id, _targets, ctx) do
    case Context.player(ctx, player) do
      %{position: position} ->
        tag = {:hologram, player}

        [
          {:despawn, {:spawned, tag}},
          {:spawn, @hologram, position, %{tag: tag, only_for: player, keep_height: true}},
          {:follow_spline, {:spawned, tag}, way(spell4_id), @speed},
          {:timer, tag, @life_ms}
        ]

      _ ->
        :ok
    end
  end

  @impl true
  def on_timer({:hologram, _player} = tag, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.RoseForgotten.Secret do
  @moduledoc """
  Doctor Rose (63359) in her cave, as the last step of "A Rose Forgotten" is done by talking to her: five lines no table ties
  to her (LocalizedText 595954 to 595970), in the chat and over her head, seven seconds apart, as recorded
  (wH6_A-pAxMw, 1:39:30.4, 37.0, 44.0, 51.4 and 58.0). She says them whether the quest is handed in meanwhile or not.
  Who does the last step of the same quest while she speaks starts nothing (designed).
  """
  use BezgelorWorld.Script, quest: [9614, 9615]

  @rose 63_359
  @talk_index 5
  @lines [595_954, 595_959, 595_960, 595_963, 595_970]
  @apart_ms 6_900

  @doc "Her lines, and the time from one to the next (ms)."
  def lines, do: {@lines, @apart_ms}

  @impl true
  def on_load(_ctx), do: {[], %{speaking: false}}

  @impl true
  def on_objective_update(_player, _quest, @talk_index, 1, ctx) do
    case state(ctx) do
      %{speaking: true} -> :ok
      s -> {say(@lines), %{s | speaking: true}}
    end
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:next, []}, _data, ctx), do: {[], %{state(ctx) | speaking: false}}
  def on_timer({:next, lines}, _data, _ctx), do: say(lines)
  def on_timer(_name, _data, _ctx), do: :ok

  defp say([line | rest]),
    do: [{:say, {:creature_id, @rose}, {:text_id, line}}, {:timer, {:next, rest}, @apart_ms}]
end
