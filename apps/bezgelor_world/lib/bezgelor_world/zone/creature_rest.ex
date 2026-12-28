defmodule BezgelorWorld.Zone.CreatureRest do
  @moduledoc """
  Creatures that rest between walks (`BezgelorData.RestCycles`, `BezgelorCore.RestCycle`): a
  Shoveljaw lies dug into the ground with only its back showing, now and then comes up, walks a
  few metres around its spawn and digs in again; a Whimthorn stays hidden as a plant until it is
  disturbed.

  The poses are StandStates with an emote (ServerEntityStandState). The rest pose is StandState
  7 (Emote) with Emotes 80, whose loop is Default_Cast_Burrow_Loop (ModelSequence 822): on
  Boulderback.m3 and StemDragon.m3 the clip with the body in the ground. Default_Sleep is not
  used as the pose: Boulderback.m3 has two clips for it, one dug in and one lying on top of the
  ground, and the client picks either; StemDragon.m3's lies on top. The Shoveljaw's way down
  is `/sleep` (StandState 2, Emotes 32): from Default_Stand the client plays
  Default_StandtoSleep (ModelSequenceTransition), whose clip is Special_Burrow_Down, and the
  pose follows `down_ms` later. The way up is Emotes 151 (Default_Cast_Burrow_Up); then
  StandState Stand (0) before it walks. Stand is also the start of the way down: after a fight
  the unit is in State0 (3), whose idle (AP_State0_Idle) these models lack.

  A resting creature is created in its pose (StandState stat, `:pose`), and a viewer who comes
  later is told the pose right after the create (`BezgelorProtocol.CreatureView`). A fight
  (`CreatureCombat.combat_stance/2`: Stand) brings it up; after a fight or a respawn it stands
  `settle_ms`, then lies down where it is.

  A walk goes only over the terrain (`BezgelorData.Terrain`) and only where it is not steep: the
  server has no other picture of the ground, and a straight line in a random direction ran into
  rock walls. Without terrain data it does not walk: it comes up, stands and lies down again.
  """

  alias BezgelorCore.{AI, Movement, RestCycle}
  alias BezgelorData.RestCycles
  alias BezgelorProtocol.Packets.World.ServerEntityStandState
  alias BezgelorWorld.CreatureViewers

  # A walk is tried in this many random directions before the creature stays where it is.
  @walk_tries 8
  # The ground along a walk, sampled about every metre, may rise or fall this much from one sample
  # to the next (a slope of 40 degrees), and this much overall.
  @max_step 0.85
  @max_climb 3.0

  @doc """
  A creature just built from its spawn: one that rests is created in its pose, its first rest
  not drawn yet. World objects and patrolling spawns do not rest.
  """
  @spec spawned(map()) :: map()
  def spawned(%{entity: %{creature_id: creature_id}} = c) do
    with %{pose: pose} <- RestCycles.get(creature_id),
         true <- (get_in(c, [:spawn_def, :entity_type]) || 0) == 0,
         # A spawn the captures give a patrol walks it (one of Algoroc's two captured Crushers).
         false <- match?(%AI{patrol_enabled: true}, Map.get(c, :ai)) do
      c |> Map.put(:rest, RestCycle.spawned()) |> Map.put(:pose, pose)
    else
      _ -> c
    end
  end

  def spawned(c), do: c

  @doc "Whether a creature has a rest cycle."
  @spec rests?(map()) :: boolean()
  def rests?(c), do: Map.has_key?(c, :rest)

  @doc "A fight or a respawn: it stands (what the client now shows), and lies down later."
  @spec disturbed(map()) :: map()
  def disturbed(%{rest: nil} = c), do: c
  def disturbed(%{rest: _} = c), do: c |> Map.put(:rest, nil) |> Map.delete(:pose)
  def disturbed(c), do: c

  @doc """
  One idle tick of a resting creature: `{action, creature}`, the action being `:none`, `:rise`,
  `:lie_down`, `:hold` (told to its viewers here) or `{:walk, path}` (the AI walks it; the zone
  sends the path and moves the entity to its end). `:skip` for a creature that does not rest
  now: none, a patrolling one, or one that `may?` not (scripted without the `ambient_emotes`
  flag, busy, under crowd control).
  """
  @spec step(map(), integer(), boolean(), (() -> float())) :: {term(), map()} | :skip
  def step(c, now, may?, rand \\ &:rand.uniform/0)

  def step(%{rest: rest, ai: %AI{state: state} = ai, entity: entity} = c, now, true, rand)
      when state in [:idle, :wandering] do
    case RestCycles.get(entity.creature_id) do
      nil ->
        :skip

      entry ->
        {action, rest} = RestCycle.step(rest, entry, now, state == :wandering, rand)
        c = %{c | rest: rest}

        case action do
          :none ->
            {:none, c}

          :rise ->
            send_pose(entity.guid, entry.up || stand())
            {:rise, Map.delete(c, :pose)}

          :lie_down ->
            send_pose(entity.guid, stand())
            send_pose(entity.guid, entry.down || entry.pose)
            {:lie_down, Map.put(c, :pose, entry.pose)}

          :hold ->
            if entry.down, do: send_pose(entity.guid, entry.pose)
            {:hold, c}

          {:walk, metres} ->
            send_pose(entity.guid, stand())
            walk(c, metres, ai, now, rand)
        end
    end
  end

  def step(_c, _now, _may?, _rand), do: :skip

  defp stand, do: {ServerEntityStandState.stand(), 0}

  # A walk to a point `metres` from the spawn, over the terrain at the height the creature stands above
  # it at its spawn (a Shoveljaw's spawn is half in the ground, as in retail), in the first of a few
  # random directions whose ground is not steep. None: it stays where it is.
  defp walk(%{entity: entity} = c, metres, ai, now, rand) do
    case ground_fn(Map.get(c, :world_id), c.spawn_position) do
      nil ->
        {:none, c}

      ground ->
        {sx, _sy, sz} = c.spawn_position

        path =
          Enum.find_value(1..@walk_tries, fn _ ->
            angle = rand.() * 2 * :math.pi()
            walkable(entity.position, {sx + metres * :math.sin(angle), sz + metres * :math.cos(angle)}, ground)
          end)

        if path do
          duration = Movement.path_duration(path, ai.wander_speed)
          {{:walk, path}, %{c | ai: AI.start_wander(ai, path, duration, now)}}
        else
          {:none, c}
        end
    end
  end

  @doc false
  # The path from `from` to `{dx, dz}` over the ground (`ground.(x, z)`, nil where there is none): a point
  # about every metre, or nil when the ground is missing or steep along it. Public for the tests.
  def walkable({fx, fy, fz}, {dx, dz}, ground) do
    steps = max(1, ceil(:math.sqrt((dx - fx) ** 2 + (dz - fz) ** 2)))

    points =
      for i <- 1..steps do
        {x, z} = {fx + (dx - fx) * i / steps, fz + (dz - fz) * i / steps}
        {x, ground.(x, z), z}
      end

    heights = [fy | Enum.map(points, &elem(&1, 1))]

    cond do
      Enum.any?(heights, &is_nil/1) -> nil
      heights |> Enum.chunk_every(2, 1, :discard) |> Enum.any?(fn [a, b] -> abs(b - a) > @max_step end) -> nil
      abs(List.last(heights) - fy) > @max_climb -> nil
      true -> [{fx, fy, fz} | points]
    end
  end

  # The terrain under {x, z} plus the spawn's height above the terrain (nil where there is none), or nil
  # without terrain under the spawn.
  defp ground_fn(world_id, {sx, sy, sz}) when is_integer(world_id) do
    case BezgelorData.Terrain.height_at(world_id, sx, sz) do
      base when is_number(base) ->
        offset = sy - base

        fn x, z ->
          case BezgelorData.Terrain.height_at(world_id, x, z) do
            h when is_number(h) -> h + offset
            _ -> nil
          end
        end

      _ ->
        nil
    end
  end

  defp ground_fn(_world_id, _spawn), do: nil

  defp send_pose(guid, {state, emote}) do
    packet = %ServerEntityStandState{unit_id: guid, stand_state: state, emote_id: emote}
    {:ok, writer} = ServerEntityStandState.write(packet, BezgelorProtocol.PacketWriter.new())
    data = BezgelorProtocol.PacketWriter.to_binary(writer)

    for pid <- CreatureViewers.viewers(guid),
        do: BezgelorProtocol.Connection.send_packet(pid, :server_entity_stand_state, data)

    :ok
  end
end
