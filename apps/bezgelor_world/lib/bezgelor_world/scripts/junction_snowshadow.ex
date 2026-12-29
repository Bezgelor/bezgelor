defmodule BezgelorWorld.Scripts.JunctionSnowshadow do
  @moduledoc """
  The Black Hoods' raid on Junction Snowshadow (Whitevale, Exile): the way in, "High Level Infiltration" (5108; GitHub
  #3833), and the way out, "Escape from Junction Snowshadow" (5112; GitHub #3835).

  Recordings: https://www.youtube.com/watch?v=cEjp957jYxA&t=670s (the live game, 2015: 5108 from 11:10 to 12:50, 5112 from
  17:05 to 18:09) and https://www.youtube.com/watch?v=s81vlgryVcE&t=53s (the beta, 2014: 5112 from 0:53).

    * **In.** Agent Hawke's chopper on the pad of Thermock Hold (20221) flies its rider to the base (`vehicle_routes.json`,
      Spline2 5468) while he talks to them over the Datachron, and lets them out high over it. The rocket pack (Spell4 28444:
      the pack, its flame, a fifth of the gravity for 8 s) brings them down unhurt (29137); it gives out on the way, and
      Hawke has a word for that too. The jump (7320) is done 10.8 s after it, some 20 m over the ground, as in the recording; for a
      player who left in the air, by its marker.
    * **Out.** The back door of the bunker (20368) leads onto its roof (`objective_teleports.json`). The chopper there (52811)
      plays the scene over the base (`BezgelorWorld.Cinematic.EscapeFromICIBase`), and the player goes on in it (20367,
      Spline2 17636), with two more calls. It hovers over the pads of Thermock Hold and lets them drop, unhurt.

  The client offers the door and the chopper only while the step of each is open. So a player who left in the middle (a
  logout in the scene, a recall from the roof) and has not spoken with Special Agent Boyd yet (7767) has them open again:
  the chopper's as they come to the roof, the door's too as they come to the bunker. The rest of 5112 is
  `BezgelorWorld.Scripts.AvrasLair`.

  Times and what is not seen: docs/design/designed-values.md, "Junction Snowshadow".
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Cinematic.EscapeFromICIBase
  alias BezgelorWorld.Script.Context

  @escape 5112
  @accepted 1
  # Steps by their index: the back door (7336), the chopper (7357), "Speak to Special Agent Boyd" (7767).
  @door 1
  @ride 2
  @boyd 4
  # The bunker's WorldZone, and its roof: the hatch, and how far round it.
  @bunker 1145
  @hatch {6371.0, -694.8, -79.2}
  @roof_radius 60.0

  @hawke 20_096
  @chopper_in 20_221
  @roof_chopper 52_811
  @chopper_out 20_367

  # What Hawke says, `{ms, text, how long it is shown}`. In: from the boarding, the chopper being 2.3 s on the pad.
  @calls_in [{2_300, 173_901, 16_500}, {18_800, 187_769, 20_500}, {39_300, 287_903, 9_500}]
  # From the jump: the good wishes at once, the excuse as the pack gives out.
  @calls_jump [{0, 407_335, 4_000}, {8_500, 407_334, 9_000}]
  # From the start of the flight home.
  @calls_out [{9_000, 302_900, 5_600}, {14_700, 302_901, 4_300}]

  # Spell4 28444 "q5108 - Base Jump Decellerator" and 29137 "q5108 - Falling Damage Prevention".
  @no_fall_damage 29_137
  @rocket_pack 28_444
  @rocket_pack_ms 600
  # "Base jump into the ICI base".
  @jump 7320
  @jumped_ms 10_800

  # ms after the use, the screen going black in a second: the chopper on the roof goes out of the player's view (the scene
  # has its own), and the scene comes out of the black. Into the scene: the flight home begins as it is black again, so that
  # the roof is not seen between the two.
  @hidden_ms 1_000
  @scene_ms 1_700
  @home_ms 21_500

  @look_ms 250
  # Given up for good after 10 s without the flight.
  @boarding_looks 40

  # guid => :in (in the chopper to the base) | {:dark, the chopper on the roof} (the black before the scene) | {:scene, it} |
  # :out (the scene seen, until they leave the zone)
  @impl true
  def on_load(_ctx), do: {[], %{}}

  # -- in

  # Every boarding, also of a player who has done the step before: they are let out as high.
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @chopper_in}, :activate, ctx),
    do: {[look(guid, 0) | calls(guid, @calls_in)], Map.put(state(ctx), guid, :in)}

  # -- out

  def on_activate(%{guid: guid}, %{creature_id: @roof_chopper, guid: chopper}, :activate, ctx) do
    if scene(ctx, guid) == nil and Context.riding(ctx, guid) == nil and boyd_open?(ctx, guid),
      do:
        {[
           {:fade, guid},
           {:timer, {:hide, guid}, @hidden_ms, chopper},
           {:timer, {:scene, guid}, @scene_ms}
         ], Map.put(state(ctx), guid, {:dark, chopper})},
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Seen to its end or skipped.
  @impl true
  def on_cinematic_end(guid, EscapeFromICIBase, ctx) do
    case scene(ctx, guid) do
      nil ->
        :ok

      chopper ->
        flight = home(ctx, guid)

        # Dead at its end: no flight and nothing kept, and the step is open again for them.
        flown? = flight != [] or Context.riding(ctx, guid) == @chopper_out
        states = if flown?, do: Map.put(state(ctx), guid, :out), else: Map.delete(state(ctx), guid)
        again = if flown?, do: [], else: [{:reset_objective, guid, @escape, @ride}]

        {[
           {:cancel_timer, {:hide, guid}},
           {:cancel_timer, {:home, guid}},
           {:show_to, guid, chopper} | again ++ flight
         ], states}
    end
  end

  def on_cinematic_end(_guid, _module, _ctx), do: :ok

  # A login, and every change of subzone.
  @impl true
  def on_enter_zone(%{guid: guid, position: at}, world_zone_id, ctx) do
    if state(ctx)[guid] == nil and boyd_open?(ctx, guid) and Context.riding(ctx, guid) == nil do
      steps = Context.quest_objectives(ctx, guid, @escape)

      back =
        cond do
          Context.distance(at, @hatch) <= @roof_radius -> [@ride]
          world_zone_id == @bunker -> [@door, @ride]
          true -> []
        end

      for index <- back, Enum.at(steps, index) == 1, do: {:reset_objective, guid, @escape, index}
    else
      :ok
    end
  end

  # -- timers

  # The chopper lets its rider out by itself, at the numbered node of its path: this hears of it.
  @impl true
  def on_timer({:look, guid}, looks, ctx) do
    case {state(ctx)[guid], Context.riding(ctx, guid), looks} do
      {:in, @chopper_in, _} -> [look(guid, :seated)]
      {:in, nil, :seated} -> jump(ctx, guid)
      # Not in it yet: the flight starts after the use of the key.
      {:in, nil, looks} when looks < @boarding_looks -> [look(guid, looks + 1)]
      _ -> {[], Map.delete(state(ctx), guid)}
    end
  end

  def on_timer({:hide, guid}, chopper, _ctx), do: [{:hide_from, guid, chopper}]

  def on_timer({:scene, guid}, _data, ctx) do
    {[{:cinematic, guid, EscapeFromICIBase}, {:timer, {:home, guid}, @home_ms}],
     Map.put(state(ctx), guid, {:scene, scene(ctx, guid)})}
  end

  def on_timer({:home, guid}, _data, ctx), do: if(scene(ctx, guid), do: home(ctx, guid), else: [])

  def on_timer({:call, guid, _}, {text, ms}, _ctx),
    do: [{:talking_head, guid, {:text, text, @hawke, %{duration_ms: ms}}}]

  def on_timer({:rocket_pack, guid}, _data, _ctx), do: [{:apply_aura, guid, @rocket_pack}]
  def on_timer({:jumped, guid}, _data, _ctx), do: [{:advance_objective, guid, @jump, 1}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    texts = for {_, text, _} <- @calls_in ++ @calls_jump ++ @calls_out, do: {:call, guid, text}

    names = for name <- [:look, :rocket_pack, :jumped, :hide, :scene, :home], do: {name, guid}
    cancel = for name <- names ++ texts, do: {:cancel_timer, name}

    # Who leaves before the scene would keep its black screen in the next world, until they log in again.
    light = if match?({:dark, _}, state(ctx)[guid]), do: [{:fade_end, guid}], else: []
    {light ++ cancel, Map.delete(state(ctx), guid)}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- helpers

  # The chopper on the roof, from the player's use of it to the end of the scene.
  defp scene(ctx, guid) do
    case state(ctx)[guid] do
      {part, chopper} when part in [:dark, :scene] -> chopper
      _ -> nil
    end
  end

  # Off home, unless they are on the way already (begun in the dark of the scene's end).
  defp home(ctx, guid) do
    if Context.riding(ctx, guid) == nil and match?(%{alive?: true}, Context.player(ctx, guid)),
      do: [{:ride_route, guid, @chopper_out} | calls(guid, @calls_out)],
      else: []
  end

  defp jump(ctx, guid) do
    {[
       {:apply_aura, guid, @no_fall_damage},
       {:timer, {:rocket_pack, guid}, @rocket_pack_ms},
       {:timer, {:jumped, guid}, @jumped_ms}
     ] ++ calls(guid, @calls_jump), Map.delete(state(ctx), guid)}
  end

  defp look(guid, looks), do: {:timer, {:look, guid}, @look_ms, looks}

  defp calls(guid, calls),
    do: for({ms, text, shown} <- calls, do: {:timer, {:call, guid, text}, ms, {text, shown}})

  # On the quest, with Boyd still to speak to.
  defp boyd_open?(ctx, guid),
    do:
      Context.quest_state(ctx, guid, @escape) == @accepted and
        Enum.at(Context.quest_objectives(ctx, guid, @escape) || [], @boyd) == 0
end
