defmodule BezgelorWorld.Scripts.UltimateProtogames.ElementalHospital do
  @moduledoc """
  The Escaped Patient of the Elemental Hospital (objective 2887): a Protostar Intern (Creature2 67452) comes with one of the first four
  waves, attuned to its element, and runs round the hall for a minute looking for a way out. Killed, the challenge is won; after the
  minute the intern has escaped and it is not. The room itself (the waves, the Elemental Master, the clocks) is the run's
  (`BezgelorWorld.Scripts.UltimateProtogames`), which hears this script's `mechanic` signal as it hears a boss's.

  The way and the times are `routes.rooms.elemental_hospital.intern` in `ultimate-protogames.json`.
  """
  use BezgelorWorld.Script, map: 2980

  require Logger

  alias BezgelorData.Instances
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow, as: StoryPanel

  @world 2980
  @intern 67_452

  @doc "The way and the times."
  def intern, do: get_in(Instances.for_world(@world) || %{}, ["routes", "rooms", "elemental_hospital", "intern"]) || %{}

  # Which of the waves the intern comes with is drawn for each run.
  @impl true
  def on_load(_ctx), do: {[], %{wave: Enum.random(intern()["waves"]), came?: false}}

  # A wave is there when its first creature is.
  @impl true
  def on_add_to_map(%{type: :creature, creature_id: id}, ctx) do
    case state(ctx) do
      %{came?: false, wave: %{"creature" => ^id} = wave} = s -> {escape(wave), %{s | came?: true}}
      _ -> :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, creature_id: @intern}, _killer, _ctx) do
    Logger.info("[Dungeon] Ultimate Protogames: the Protostar Intern was stopped", zone_id: @world)
    [{:cancel_timer, :escaped}, {:signal, :map, "mechanic", %{"event" => "intern_stopped"}}]
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer(:escaped, _data, _ctx), do: [{:despawn, {:spawned, :intern}}, say(intern()["escaped_text"])]
  def on_timer(_name, _data, _ctx), do: :ok

  # The intern only runs: a hit does not turn them round to fight.
  defp escape(wave) do
    %{"way" => [at | _] = way, "faction" => faction, "speed" => speed, "stays_ms" => stays} = intern()
    Logger.info("[Dungeon] Ultimate Protogames: a Protostar Intern tries to escape", zone_id: @world)

    [
      {:spawn, @intern, place(at), %{tag: :intern, level: 50, faction: faction, loot: false, experience: false}},
      {:set_flags, {:spawned, :intern}, %{passive: true, never_fights: true}},
      {:patrol, {:spawned, :intern}, Enum.map(way, &place/1), speed: speed, mode: :cyclic},
      {:timer, :escaped, stays},
      say(wave["text"])
    ]
  end

  defp say(text_id), do: {:packet, :players, StoryPanel.new(:urgent, text_id, duration_ms: intern()["panel_ms"])}
  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}
end
