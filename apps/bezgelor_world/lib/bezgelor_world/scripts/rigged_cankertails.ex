defmodule BezgelorWorld.Scripts.RiggedCankertails do
  @moduledoc """
  The bodies of "Garbage Collection" (8059 Exile, 7669 Dominion, Southern Grimvault): a Corrupted Cankertail's body
  takes an injected explosive and blows up.

  The step's TargetGroup 4952 names three units: the live Corrupted Cankertail 37965, which nothing uses, and two dead
  ones with the activate spell "Planting Explosives" (41350, hold the key for 4 s): the Dead Corrupted Cankertail
  39197, captured lying about the Fractured Fields and the Shattered Sands, and "Corrupted Cankertail DEAD" 39225, of
  the live one's size and rank. Retail recordings of both quests
  (https://www.youtube.com/watch?v=9ut0rawRCrw&t=1452 and https://www.youtube.com/watch?v=KAH4XsSM9j0&t=375) show:

    * the player plants the first charge on a body nobody killed (8059; the recording of 7669 is cut there);
    * a Cankertail killed counts nothing. 1.1 to 2.3 s after its death (four kills) its body is another unit in the same place,
      with the quest's mark, which takes a charge like the others;
    * as the charge is planted the body casts "Exploding Scrabs" (41355, "Cankcussive Blast" on Jabbithole's pages of both
      units): a circle of 10 m, 2.5 s later the blast (Damage, ForcedMove), and the body is gone (its DespawnUnit row).
      No Spell4Effects row names 41355: the script casts it when the charge is planted.

  Designed (docs/design/designed-values.md, "Garbage Collection"): the delay within the recorded span, how long a body
  nobody uses stays, and whose it is. The recordings show one player alone. Here each player who takes quest credit for
  the kill and has the step open gets a body of their own that nobody else sees, so one kill serves a whole group; the
  ones lying about are there for everybody.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context

  @live 37_965
  @killed 39_225
  @found 39_197
  @quests [8059, 7669]
  # QuestState: accepted, with the step still to do (it is the only one of either quest).
  @accepted 1
  @blast 41_355
  # The blast as the recordings show it is Spell4VisualGroup 7977: the purple explosion and its green strands, which wait
  # for the 2.5 s of the cast themselves, and pieces of meat. In the last client no spell names that group, and 41355 one
  # with sounds only (19737): so they are sent beside the cast. The pieces fly on when the body has gone, so an invisible
  # unit of the client's for such visuals carries them (19169, the row of 39680 without its wait).
  @blast_visuals [19_168, 19_410]
  @pieces 19_169
  @carrier 44_309
  @friendly_to_all 219
  @cast_ms 2_500
  @pieces_ms 2_200
  @seen_from 155.0
  # The bodies' Creature2 modelScale, which the pieces have too.
  @scales %{@found => 0.75, @killed => 1.2}

  @turn_ms 1_500
  @body_ms 60_000
  # A body in use when its time is up: looked at again.
  @again_ms 5_000
  # From the start of the blast's cast (2.5 s) until the body has gone, with time to spare: no second blast.
  @blast_ms 5_000

  @doc "How long after its death a Cankertail's body is the one to use (ms)."
  def turn_ms, do: @turn_ms

  @doc "How long a killed Cankertail's body stays when nobody uses it (ms)."
  def body_ms, do: @body_ms

  @doc """
  Is Creature2 `creature_id` a body the quest rigs? With the charge in it it lies before the player who planted it for
  the 2.5 s until it blows up, where a unit used up would leave their view (`Zone.Instance`).
  """
  @spec body?(non_neg_integer()) :: boolean()
  def body?(creature_id), do: creature_id in [@found, @killed]

  @impl true
  def on_unit_death(%{type: :creature, creature_id: @live, guid: guid} = unit, _killer, ctx) do
    case rigging(ctx, Map.get(unit, :credited, [])) do
      [] -> :ok
      players -> [{:timer, {:turn, guid}, @turn_ms, players}]
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer({:turn, guid}, players, ctx) do
    # Who left the zone or is done with the step in the meantime gets none; the corpse stays when nobody does.
    with [_ | _] = players <- rigging(ctx, players),
         %{} = dead <- Enum.find(Context.bodies(ctx, @live), &(&1.guid == guid)) do
      %{position: at, rotation: {yaw, _, _}, level: level} = dead
      # The tag carries the live unit's id, which a respawn keeps: a body left from its last death goes, unless it is
      # in use; then the new timer takes it with the new ones.
      tag = {:body, guid}

      [{:despawn, unused(ctx, tag)}] ++
        for(player <- players, do: {:spawn, @killed, at, %{tag: tag, yaw: yaw, level: level, only_for: player}}) ++
        [{:clear_corpse, guid}, {:timer, tag, @body_ms}]
    else
      _ -> :ok
    end
  end

  def on_timer({:body, _guid} = tag, _data, ctx) do
    unused = unused(ctx, tag)
    [{:despawn, unused}] ++ if(Context.spawned(ctx, tag) -- unused == [], do: [], else: [{:timer, tag, @again_ms}])
  end

  def on_timer({:pieces, guid} = tag, _data, _ctx),
    do: [{:visual_effect, {:spawned, tag}, @pieces, @seen_from}, {:timer, {:pieces_gone, guid}, @pieces_ms}]

  def on_timer({:pieces_gone, guid}, _data, _ctx), do: [{:despawn, {:spawned, {:pieces, guid}}}]

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  # (Two players can hold the key at one body: both have planted a charge, and it blows up once.)
  def on_activate(player, %{creature_id: id} = body, :activate, ctx) when id in [@found, @killed],
    do: if(Context.casting?(ctx, body.guid), do: :ok, else: blow_up(body, player.guid, ctx))

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp blow_up(%{guid: guid, creature_id: id, position: at}, player, ctx) do
    tag = {:pieces, guid}
    carrier = %{tag: tag, scale: @scales[id], faction: @friendly_to_all}
    # A killed one's body is this player's alone, and so are its pieces and its blast: nobody else sees the circle.
    {carrier, spared} =
      if id == @killed,
        do: {Map.put(carrier, :only_for, player), for(%{guid: other} <- Context.players(ctx), other != player, do: other)},
        else: {carrier, []}

    [{:cast, guid, @blast, guid, spared: spared}, {:hold, guid, @blast_ms}] ++
      for(visual <- @blast_visuals, do: {:visual_effect, guid, visual, @seen_from}) ++
      [{:spawn, @carrier, at, carrier}, {:timer, tag, @cast_ms}]
  end

  defp rigging(ctx, players),
    do: Enum.filter(players, fn player -> Enum.any?(@quests, &(Context.quest_state(ctx, player, &1) == @accepted)) end)

  defp unused(ctx, tag),
    do: Enum.reject(Context.spawned(ctx, tag), &(Context.casting?(ctx, &1) or being_rigged?(ctx, &1)))

  # Somebody holds the key at it: their window is on the unit they have as their target, or near enough to be on it.
  defp being_rigged?(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{position: at} ->
        ctx |> Context.players_in_range(at, 8.0) |> Enum.any?(&Context.interaction_open?(ctx, &1.guid, 41_350))

      nil ->
        false
    end
  end
end
