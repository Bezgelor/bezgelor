defmodule BezgelorWorld.Scripts.GenesisChamber do
  @moduledoc """
  The Genesis Chamber (WorldZone 2867) of the Nursery in Blighthaven, round the fight with Elyona the Mad
  (`BezgelorWorld.Scripts.ElyonaTheMad`):

    * a player who arrives sees `BezgelorWorld.Cinematic.ElyonaTheMadIntro`, as in three recordings of the live game
      (https://www.youtube.com/watch?v=s_dsM-5JwJQ). In a fourth, of 2019, a player who had been there before arrives
      without it. So it plays once for each player until the server starts again, and not to one who has completed
      "Descent Into Madness" (9017). A guess: no recording shows which of the two decides. The scene has an Elyona of its
      own, so the real one is out of that player's view while it plays. Who logs in beside her gets no scene (ours);
    * when she dies a "Portal to Surface" (Creature2 59947) opens where she stood, 3.5 s later, and stays until she is back
      (reference: https://www.youtube.com/watch?v=4hUPQHcs774 at 5:09 and at 3:21). It takes whoever uses it to the
      Nursery's door (`objective_teleports.json`).

  Designed values: docs/design/designed-values.md, "Elyona the Mad".
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Cinematic.ElyonaTheMadIntro
  alias BezgelorWorld.Script.Context

  @zone 2867
  @quest 9017
  @completed 3

  @elyona 52_295
  @portal 59_947
  # WorldLocation2 41267, her place.
  @centre {2539.015, -1194.991, -8822.056}
  @place {2539.015, -8822.056}
  # Who logs in this near to her gets no scene: a fight may be on, and the scene cannot be left. The way in is 248 m off.
  @fight_m 100.0
  @opens_ms 3_500
  @look_ms 1_000
  # Arriving: the client's loading screen and a moment of the chamber, then black for the change to the scene.
  @arrival_ms 2_000
  @black_ms 1_200
  # The longest a scene is given past its end (`Zone.ScriptHooks`).
  @late_ms 15_000

  @impl true
  # (`coming`: who waits for the scene, `:arrived` with the chamber in view or `:black`)
  def on_load(_ctx), do: {[], %{seen: MapSet.new(), coming: %{}}}

  @impl true
  def on_enter_zone(%{guid: guid}, @zone, ctx) do
    %{seen: seen, coming: coming} = s = state(ctx)

    if MapSet.member?(seen, guid) or is_map_key(coming, guid) or
         quest_state(ctx, guid, @quest) == @completed,
       do: :ok,
       else:
         {[{:timer, {:arrived, guid}, @arrival_ms, guid}],
          %{s | coming: Map.put(coming, guid, :arrived)}}
  end

  def on_enter_zone(_player, _zone, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, ElyonaTheMadIntro, ctx),
    do: [{:cancel_timer, {:scene, guid}} | show(guid, ctx)]

  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  # Who leaves the map before the scene would keep the black screen in the next one, until they log in again.
  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    cancel = for step <- [:arrived, :black, :scene], do: {:cancel_timer, {step, guid}}
    {step, s} = arrived(guid, ctx)
    {cancel ++ if(step == :black, do: [{:fade_end, guid}], else: []), s}
  end

  def on_remove_from_map(_unit, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, creature_id: @elyona}, _killer, _ctx),
    do: [{:timer, :portal, @opens_ms}]

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer(:portal, _data, _ctx),
    do: [{:spawn, @portal, @centre, tag: :portal}, {:timer, :back, @look_ms}]

  # (a respawn tells no script: while the portal stands, look whether she is back)
  def on_timer(:back, _data, ctx) do
    if Enum.any?(elyona(ctx), &match?(%{alive?: true}, Context.creature(ctx, &1))),
      do: [{:despawn, {:spawned, :portal}}],
      else: [{:timer, :back, @look_ms}]
  end

  # The chamber was in view for a moment: the screen goes black, and the scene comes out of it.
  def on_timer({:arrived, guid}, guid, ctx) do
    if arriving?(guid, ctx) do
      s = state(ctx)

      {[{:fade, guid}, {:timer, {:black, guid}, @black_ms, guid}],
       %{s | coming: Map.put(s.coming, guid, :black)}}
    else
      {_step, s} = arrived(guid, ctx)
      {[], s}
    end
  end

  # (the scene ends the black by itself; without the scene, for who died meanwhile, it has to be ended)
  def on_timer({:black, guid}, guid, ctx) do
    {_step, s} = arrived(guid, ctx)

    case player(ctx, guid) do
      %{alive?: true} ->
        {[
           {:cinematic, guid, ElyonaTheMadIntro},
           {:timer, {:scene, guid}, ElyonaTheMadIntro.duration_ms() + @late_ms, guid}
           | for(unit <- elyona(ctx), do: {:hide_from, guid, unit})
         ], %{s | seen: MapSet.put(s.seen, guid)}}

      _ ->
        {[{:fade_end, guid}], s}
    end
  end

  # (the client never said that the scene ended, or the scene never began and the black still stands)
  def on_timer({:scene, guid}, guid, ctx), do: [{:fade_end, guid} | show(guid, ctx)]
  def on_timer(_name, _data, _ctx), do: :ok

  # Still in the chamber (not back through the pad), and not beside her.
  defp arriving?(guid, ctx) do
    case player(ctx, guid) do
      %{position: at} ->
        Context.world_zone(ctx, guid) == @zone and Context.distance(at, @centre) > @fight_m

      _ ->
        false
    end
  end

  # How far the player was on the way to the scene (nil: not waiting for it), and the state without them.
  defp arrived(guid, ctx) do
    s = state(ctx)
    {step, coming} = Map.pop(s.coming, guid)
    {step, %{s | coming: coming}}
  end

  defp show(guid, ctx), do: for(unit <- elyona(ctx), do: {:show_to, guid, unit})

  # (her body and one waiting to come back too: she may die while somebody watches the scene)
  defp elyona(ctx), do: Context.placed_at(ctx, @elyona, @place, 1.0)
end
