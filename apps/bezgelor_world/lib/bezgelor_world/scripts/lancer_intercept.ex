defmodule BezgelorWorld.Scripts.LancerIntercept do
  @moduledoc """
  "Lancer Intercept" (public event 287, Southern Auroria, the Gold Legion Listening Post, world 22; GitHub #369): how it
  starts, and the way back from the ship. The course of the event is `BezgelorWorld.Scripts.LancerIntercept.Event`.

  Technician Bayliss gives the quest "What is going on here?" (7660), which has no steps: "We need to intercept the
  Exile attack plans before it's too late!" The client refuses it to whoever is in the event (prerequisite 14685), so it
  is the call to it, and handing it in starts the event. Whoever has answered that call before starts it by coming into
  the post.

  The Starlance hangs 150 m under the post on the same map, and no way leads out of it. Once the event is over everybody
  aboard is put back on the floor where the teleporter stood.

  Designed: docs/design/designed-values.md, "Lancer Intercept".
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.LancerIntercept.Event

  @event 287
  @call 7660
  # WorldZone "Gold Legion Listening Post".
  @post 2019
  # WorldLocation2 on the post's floor, 2 m under the teleporter's.
  @ashore 29_888
  # Designed: the rest between two runs, and how long the players stay aboard after the end (the captain's loot).
  @rest_ms 300_000
  @stay_ms 15_000
  # The ship's hull, round the client's three markers in it, with its rooms.
  @middle {-947.0, -1322.0}
  @beam 100.0
  @length 150.0
  @top -1_000.0
  @bottom -1_100.0

  @doc "The WorldLocation2 where the players are put back."
  def ashore, do: @ashore

  @doc "Is a position aboard the Starlance?"
  def aboard?({x, y, z}) do
    {mx, mz} = @middle
    y < @top and y > @bottom and abs(x - mx) < @beam and abs(z - mz) < @length
  end

  @doc """
  The players (guids) in the post or aboard: the event's members. Aboard it goes by the position, as the map's own zones are
  flat: a capture has the crew on the bridge in "Auroria" (1547), and the rest of the ship in the post over it.
  """
  def there(ctx) do
    for p <- Context.players(ctx),
        aboard?(p.position) or Context.world_zone(ctx, p.guid) == @post,
        do: p.guid
  end

  # `free_at`: when the post's next visitor may start the event; `leaving`: the players aboard are about to be put back.
  @impl true
  def on_load(_ctx), do: {[], %{free_at: nil, leaving: false}}

  @impl true
  def on_quest_state_change(_player, @call, state, old, _ctx) do
    if state == QuestLog.state(:completed) and old != nil, do: start(), else: :ok
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: guid, position: position}, world_zone_id, ctx) do
    s = state(ctx)
    answered? = Context.quest_state(ctx, guid, @call) == QuestLog.state(:completed)

    cond do
      # (who was on the way when the teleporter closed, or left the game aboard)
      aboard?(position) ->
        if s.leaving or Event.teleporter_open?(ctx), do: :ok, else: put_back(guid)

      world_zone_id == @post and answered? and (s.free_at == nil or now(ctx) >= s.free_at) ->
        start()

      true ->
        :ok
    end
  end

  @impl true
  def on_public_event_finish(@event, _result, ctx),
    do: {[{:timer, :put_back, @stay_ms}], %{free_at: now(ctx) + @rest_ms, leaving: true}}

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_timer(:put_back, _data, ctx) do
    aboard = for p <- Context.players(ctx), aboard?(p.position), do: p.guid
    {Enum.flat_map(aboard, &put_back/1), %{state(ctx) | leaving: false}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # (A start while it runs does nothing.)
  defp start, do: [{:public_event, :start, @event}]

  defp put_back(guid), do: [{:teleport, guid, {:world_location, @ashore}}]
end

defmodule BezgelorWorld.Scripts.LancerIntercept.Event do
  @moduledoc """
  The course of Lancer Intercept (public event 287; GitHub #369). No capture or recording of the event is known.

  **What the client's tables give**: the two steps with their texts, counts and places, and the five minutes of the second;
  the use of a Decryption Station (Spell4 40710, a window in which the player has to hit the beat twice), offered only
  while the first step is open; Bayliss's two calls after it; the teleporter's effect (Creature2 37793), seen only while
  the second step is open. The twelve stations, the ship's crew and Lancer Stonework stand where a capture had them.

  **What is ours**: that every won window decrypts one message, at whichever station, and that the teleporter leads to the
  marker at the far end of the ship.
  """
  use BezgelorWorld.Script, public_event: 287, name: "LancerIntercept.Event"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.LancerIntercept
  alias BezgelorWorld.Zone.PublicEvents

  @event 287
  @messages 1096
  @stonework 1114

  @dominion 166
  @station 37_767
  @captain 37_764
  @teleporter 37_793
  # WorldLocation2: the second step's marker in the post, and where its direction sends the players aboard (the bridge).
  @teleporter_at 40_213
  @bridge 29_849
  # CommunicatorMessages: "We have their plans! ...", which goes on with "Time is short; I'm opening a portal ...".
  @plans 3_741
  # How often the script looks who is in the post and aboard.
  @look_ms 1_000

  @doc "Is the teleporter open in this zone (the step to kill Lancer Stonework)?"
  def teleporter_open?(ctx), do: active?(ctx, @stonework)

  # `opened`: has the teleporter been opened; `members`: the players last named as the event's.
  @impl true
  def on_load(_ctx), do: {[], %{opened: false, members: []}}

  @impl true
  def on_timer(:look, _data, ctx), do: look(ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  # Who takes part is the script's to say (the definition's `scope`).
  defp look(ctx) do
    s = state(ctx)
    again = {:timer, :look, @look_ms}

    case Enum.sort(LancerIntercept.there(ctx)) do
      members when members == s.members -> [again]
      members -> {[{:public_event, :members, @event, members}, again], %{s | members: members}}
    end
  end

  # (the uses that count are the script's alone, `script_counts`: a unit counts once for each player otherwise, and there
  # are twelve stations for twenty-four messages)
  @impl true
  def on_activate(%{guid: player, faction: @dominion}, %{creature_id: @station}, :activate, ctx) do
    if active?(ctx, @messages),
      do: [{:public_event, :advance, @event, {@messages, 1, player}}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_objective_status(_objective, _count, ctx) do
    s = state(ctx)

    if active?(ctx, @stonework) and not s.opened,
      do: {calls(ctx) ++ open() ++ captain(ctx), %{s | opened: true}},
      else: :ok
  end

  # (A won event leaves the captain's body where it fell.)
  @impl true
  def on_public_event_status(:active, ctx), do: look(ctx)
  def on_public_event_status(:success, _ctx), do: [{:despawn, {:spawned, :teleporter}}]

  def on_public_event_status(_result, _ctx),
    do: [{:despawn, {:spawned, :teleporter}}, {:despawn, {:spawned, :captain}}]

  defp calls(ctx),
    do: for(member <- Map.keys(event(ctx).members), do: {:talking_head, member, @plans})

  defp open,
    do: [{:spawn, @teleporter, place(@teleporter_at), %{tag: :teleporter, keep_height: true}}]

  # Lancer Stonework stands on his bridge all day. If he was killed in the run before and is not back, another comes.
  defp captain(ctx) do
    if Context.living(ctx, @captain) == [],
      do: [{:spawn, @captain, place(@bridge), %{tag: :captain, keep_height: true}}],
      else: []
  end

  defp place(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp active?(ctx, objective),
    do:
      match?(
        %{status: :active, objectives: %{^objective => %{status: :active}}},
        event(ctx)
      )

  defp event(ctx), do: PublicEvents.get(ctx.z).events[@event]
end

defmodule BezgelorWorld.Scripts.LancerIntercept.Teleporter do
  @moduledoc """
  The teleporter to the Starlance (Creature2 37793, `BezgelorWorld.Scripts.LancerIntercept.Event`): a player of the
  Dominion who steps into it is aboard. The effect hangs 2 m over the floor, so the range is a step wider than that.
  """
  use BezgelorWorld.Script, creature: [37_793], range: 3.0, name: "LancerIntercept.Teleporter"

  @dominion 166
  # WorldLocation2 at the ship's far end, 206 m from the bridge; its facing looks along the ship.
  @aboard 29_856

  @doc "The WorldLocation2 where the teleporter leads."
  def aboard, do: @aboard

  @impl true
  def on_enter_range(%{guid: player, faction: @dominion}, _ctx),
    do: [{:teleport, player, {:world_location, @aboard}}]

  def on_enter_range(_player, _ctx), do: :ok
end
