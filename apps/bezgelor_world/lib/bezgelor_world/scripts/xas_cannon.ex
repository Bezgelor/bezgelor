defmodule BezgelorWorld.Scripts.XasCannon do
  @moduledoc """
  The XAS Retrofitted Cannon (Creature2 37346) of Rockridge Hollow, Algoroc: "Small But Effective" (7618) and the challenge
  "Bull's-Eye!" (621), as two recordings of the live game show them
  (https://www.youtube.com/watch?v=OQuXy0yw_fA&t=404 and https://www.youtube.com/watch?v=sVtq91ypp1s&t=1650, November 2018).

  Its activate spell (Spell4 40526, 3 s) holds the player 7.5 s, makes them invisible, gives them the one key of the
  Retrorocket Pack and lifts and launches them 6.5 and 7 s after the cast. The player's own client flies that launch, the
  way the character faces, and keeps the control, so the rockets work in the air. This script does what the spell's rows
  do not hold:

    * the picture goes black, and behind it the player is put into the cannon, facing as it does (WorldLocation2 29478);
    * the countdown, a panel every 1.5 s;
    * Lulu Blackbush's two calls: as a player on the quest comes up to the cannon, and after their first landing in the pond;
    * the points of the challenge: each landing in the pond adds to it, the more the closer to the drain in its middle.

  docs/design/designed-values.md, "The XAS cannon of Rockridge Hollow".
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.{
    ServerGameCameraRotation,
    ServerStoryPanelCustomShow,
    ServerUnitInUse
  }

  alias BezgelorWorld.Script.Context

  @cannon 37_346
  @enter 40_526
  @quest 7618
  @accepted 1
  @achieved 2
  @challenge 621

  # WorldLocation2 29478: the cannon's own place and facing.
  @inside {3706.188, -927.624, -3326.493}
  @inside_yaw 2.565634
  # The camera looks over the cannon at the pond, whichever way it was turned before (radians, down).
  @camera_pitch -0.03
  # Beside the cannon, on its platform: for who logs in where the cannon stands.
  @beside {3711.7, -927.7, -3325.3}
  @in_cannon_m 1.5

  # From the end of the cast (the recordings): the picture is black, and comes back with the first of the three panels.
  @black_ms 1_000
  @launch_ms 7_000
  # {ms, LocalizedText "3...", "2...", "1..."}, StoryPanel 1330 to 1332: 1 s each.
  @countdown [{2_000, 106_576}, {3_500, 106_578}, {5_000, 106_579}]
  @panel_ms 1_000

  # CommunicatorMessages.
  @remember_the_rockets 3739
  @splashdown 3745

  # WorldLocation2 29551, the challenge's place: the pond. The height is the water's, from the client's map (the marker is
  # 0.65 m over it).
  @pond {3625.226, -941.5, -3194.969}
  @pond_m 22.36
  # The XAS Warp Pipe (37651) at its bottom, the bull's eye.
  @drain {3623.018, -3192.411}
  # {metres from the drain, points}: in the recordings a landing adds 5, 10 or 50.
  @rings [{5.0, 50}, {10.0, 10}]
  @points 5
  # A landing later than this after the shot is no landing of the flight.
  @flight_ms 15_000
  @look_ms 100
  # So near the terrain a player stands on it.
  @on_ground_m 2.0

  @doc "What a landing in the pond at `{x, z}` adds to the challenge."
  def points({x, z}) do
    {dx, dz} = @drain
    away = :math.sqrt((x - dx) ** 2 + (z - dz) ** 2)
    Enum.find_value(@rings, @points, fn {metres, points} -> if away <= metres, do: points end)
  end

  @doc "Where a player sits in the cannon, and the way they face: `{position, yaw}`."
  def inside, do: {@inside, @inside_yaw}

  @doc "Is `position` in the water of the pond?"
  def in_pond?({x, y, z}) do
    {px, surface, pz} = @pond
    y <= surface and :math.sqrt((x - px) ** 2 + (z - pz) ** 2) <= @pond_m
  end

  # `reminded`, `splashed`: who heard the one and the other call for the quest they hold. `black`: whose screen is black.
  @impl true
  def on_load(_ctx),
    do: {[], %{reminded: MapSet.new(), splashed: MapSet.new(), black: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @cannon, guid: cannon}, :activate, ctx) do
    s = Context.state(ctx)

    {[
       {:fade, player},
       # (no prompt on the cannon for who sits in it)
       {:packet, player, %ServerUnitInUse{unit_id: cannon, in_use: true}},
       {:timer, {:aboard, player}, @black_ms},
       {:timer, {:fired, player}, @launch_ms, cannon}
     ] ++
       for({ms, text} <- @countdown, do: {:timer, {:count, player, text}, ms, text}),
     %{s | black: MapSet.put(s.black, player)}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:aboard, player}, _data, ctx),
    do:
      if(held?(ctx, player),
        do: [
          {:push, player, @inside, yaw: @inside_yaw},
          {:packet, player, %ServerGameCameraRotation{yaw: @inside_yaw, pitch: @camera_pitch}}
        ],
        else: :ok
      )

  # The first one comes with the picture, which clears also for who died or was freed behind it.
  def on_timer({:count, player, _}, text, ctx) do
    s = Context.state(ctx)
    clear = if MapSet.member?(s.black, player), do: [{:fade_end, player}], else: []
    panel = ServerStoryPanelCustomShow.new(:urgent, text, duration_ms: @panel_ms)

    {clear ++ if(held?(ctx, player), do: [{:packet, player, panel}], else: []),
     %{s | black: MapSet.delete(s.black, player)}}
  end

  def on_timer({:fired, player}, cannon, ctx) do
    free = {:packet, player, %ServerUnitInUse{unit_id: cannon, in_use: false}}

    if held?(ctx, player),
      do: [free, look(player, {Context.now(ctx) + @flight_ms, nil})],
      else: [free]
  end

  # `dry`: where the look before found the player on the ground beside the pond. A second such place ends the shot: who
  # walks into the water after a miss has not landed in it. (A look that reads the same place again says nothing: the
  # client sends one less often. The ground under the water's height is left out: the shallows, where a landing counts.)
  def on_timer({:flight, player}, {until, dry}, ctx) do
    case Context.player(ctx, player) do
      %{alive?: true, position: {x, _, z} = position} ->
        cond do
          in_pond?(position) -> landed(ctx, player, points({x, z}))
          Context.now(ctx) >= until -> :ok
          not on_dry_ground?(position) -> [look(player, {until, nil})]
          dry in [nil, position] -> [look(player, {until, position})]
          true -> :ok
        end

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Who leaves the world behind the black picture would keep it there.
  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    s = Context.state(ctx)

    if MapSet.member?(s.black, player) do
      timers =
        [{:aboard, player}, {:fired, player}] ++
          for({_ms, text} <- @countdown, do: {:count, player, text})

      {[{:fade_end, player} | Enum.map(timers, &{:cancel_timer, &1})],
       %{s | black: MapSet.delete(s.black, player)}}
    else
      :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # The quest is handed in, dropped or taken anew: who takes it again hears both calls again.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, old, ctx)
      when new not in [@accepted, @achieved] or old not in [@accepted, @achieved] do
    s = Context.state(ctx)

    {[],
     %{
       s
       | reminded: MapSet.delete(s.reminded, player),
         splashed: MapSet.delete(s.splashed, player)
     }}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # A player comes up to the cannon (`Scripts.XasCannon.Near`).
  @impl true
  def on_signal(:at_xas_cannon, player, ctx) do
    s = Context.state(ctx)

    if Context.quest_state(ctx, player, @quest) == @accepted and
         not MapSet.member?(s.reminded, player),
       do:
         {[{:talking_head, player, @remember_the_rockets}],
          %{s | reminded: MapSet.put(s.reminded, player)}},
       else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # Who logged out in the cannon is not left inside its body.
  @impl true
  def on_add_to_map(%{type: :player, guid: player, position: position}, _ctx),
    do:
      if(Context.distance(position, @inside) <= @in_cannon_m,
        do: [{:push, player, @beside}],
        else: :ok
      )

  def on_add_to_map(_entity, _ctx), do: :ok

  defp landed(ctx, player, points) do
    s = Context.state(ctx)
    score = [{:challenge, player, {:advance, points}, @challenge}]

    if Context.quest_state(ctx, player, @quest) in [@accepted, @achieved] and
         not MapSet.member?(s.splashed, player),
       do:
         {score ++ [{:talking_head, player, @splashdown}],
          %{s | splashed: MapSet.put(s.splashed, player)}},
       else: score
  end

  defp look(player, data), do: {:timer, {:flight, player}, @look_ms, data}

  defp on_dry_ground?({x, y, z}) do
    {_, surface, _} = @pond
    ground = BezgelorData.Terrain.height_at(51, x, z)
    is_number(ground) and ground > surface and abs(y - ground) <= @on_ground_m
  end

  # Alive and under the hold of the cannon's spell: not somebody who logged in again meanwhile.
  defp held?(ctx, player),
    do:
      match?(%{alive?: true}, Context.player(ctx, player)) and
        Context.has_aura?(ctx, player, @enter)

  defmodule Near do
    @moduledoc "A player comes up to the cannon, within the radius of its marker (WorldLocation2 29500): told to the map script."
    use BezgelorWorld.Script, creature: 37_346, range: 10.0

    @impl true
    def on_enter_range(%{type: :player, guid: player}, _ctx),
      do: [{:signal, :map, :at_xas_cannon, player}]

    def on_enter_range(_entity, _ctx), do: :ok
  end
end
