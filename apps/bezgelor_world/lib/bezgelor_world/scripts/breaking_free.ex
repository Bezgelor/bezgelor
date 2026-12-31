defmodule BezgelorWorld.Scripts.BreakingFree do
  @moduledoc """
  "Breaking Free" (Quest2 7002, Exile, Tanglemore Den in Celestion; GitHub #4242): what breaking a Bone Trap (33127, and
  33255, twice its size) does, as three recordings of the retail quest show it ([Checkpoint,
  2014](https://www.youtube.com/watch?v=Zpf3yie7-DY&t=530), 8:50 to 11:53; [Keira Sakura,
  2014](https://www.youtube.com/watch?v=OQq_W1XLLJA&t=1300), 20:40 to 22:37; [Wintherman,
  2016](https://www.youtube.com/watch?v=S3CeqpWnU6g&t=270), 4:35 to 5:24; docs/design/designed-values.md, Quests). The count
  of a use is the general rules'.

    * **The trap** bursts: the bones fly in a cloud of white smoke, which is how the client draws its death.
    * **The Lopps** in it (33141 and 33142; one in a small trap, three in the big one) no longer cower, and one of
      them says one of four lines. Three seconds after the trap broke they run off, and a second later they are gone,
      still running.
    * **The hidden step** "Wait as the Lopp head to safety" (12931) is done four seconds after the last count, which
      achieves the quest. The client then shows no Lopp in any trap (Creature2 visibility prerequisite 12500).

  All of it is the player's alone, as the use of the trap is: for everybody else the trap stands with its Lopps in it. For the
  player both come back together, when the use's own time is over, or as the quest is dropped.

  The recordings show the direction of one run, and it is that of the shortest way out of the den; so all of them take
  the way to its mouth, over the floor of the client's map.
  """
  use BezgelorWorld.Script, map: 51, objectives: [12_931]

  alias BezgelorWorld.Script.Context

  @quest 7002
  # QuestState: accepted, achieved and completed.
  @accepted 1
  @achieved 2
  @completed 3
  @rescued 1
  @count 5
  @wait_step 12_931

  @traps [33_127, 33_255]
  @lopps [33_141, 33_142]
  # LocalizedText: the four lines in a row, named by no table. All four are in the recordings.
  @lines [306_982, 306_983, 306_984, 306_985]
  # The three Lopps of the big trap stand up to a metre from its middle.
  @in_trap 2.0

  # Read from the recordings, from the moment the trap breaks: the run starts after 2.9 to 3.0 s, and the Lopp begins to
  # fade after 4.1 s; the quest is achieved 4.0 s after the last count, twice of twice.
  @run_ms 3_000
  @gone_ms 4_000
  @safe_ms 4_000
  # The client shows a unit about 0.6 s after it is sent and fades what is taken away over 0.6 s.
  @swap_ms 400
  # Creature2 `runLand`, and about what the recording shows.
  @run_speed 10.0
  # The trap is back this long after its use has run out (`Zone.Instance`, `refresh_hidden/2`).
  @back_ms 100

  # The first 25 to 30 m of the shortest way from each trap (x, z) to the den's mouth, with 0.6 m of room on both sides.
  @ways %{
    {2153.3, -1303.6} => [
      {2147.3, -868.5, -1308.1},
      {2141.3, -868.6, -1312.6},
      {2138.4, -868.6, -1319.5},
      {2135.6, -868.6, -1326.5}
    ],
    {2102.3, -1295.1} => [
      {2108.8, -868.7, -1297.1},
      {2115.3, -868.7, -1299.1},
      {2121.8, -868.7, -1301.1},
      {2124.8, -868.5, -1304.1},
      {2126.0, -868.6, -1309.3}
    ],
    {2090.4, -1251.7} => [
      {2089.9, -868.2, -1256.7},
      {2089.4, -868.2, -1261.7},
      {2088.9, -868.4, -1266.7},
      {2094.0, -868.4, -1272.1},
      {2099.2, -868.5, -1277.4}
    ],
    {2160.5, -1155.5} => [
      {2156.9, -869.8, -1162.1},
      {2153.3, -869.5, -1168.7},
      {2149.8, -869.2, -1175.3},
      {2146.2, -869.1, -1181.9}
    ],
    {2191.5, -1167.5} => [
      {2186.2, -868.4, -1172.8},
      {2180.9, -868.4, -1178.1},
      {2175.6, -868.6, -1183.4},
      {2170.3, -868.6, -1188.7}
    ]
  }

  @impl true
  def on_activate(%{guid: player}, %{creature_id: id, guid: trap} = unit, :activate, ctx)
      when id in @traps do
    with state when state in [@accepted, @achieved] <- Context.quest_state(ctx, player, @quest),
         left when is_integer(left) <- Context.use_expires_in(ctx, player, trap),
         [_ | _] = lopps <- lopps_in(ctx, unit),
         false <- freed?(ctx, player, trap, lopps) do
      burst(player, trap) ++
        free(player, trap, lopps) ++
        [
          {:timer, {:swap, player, trap}, @swap_ms},
          {:timer, {:run, player, trap}, @run_ms},
          {:timer, {:gone, player, trap}, @gone_ms},
          {:timer, {:back, player, trap}, left + @back_ms}
        ]
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: player}, @quest, @rescued, progress, _ctx)
      when progress >= @count,
      do: [{:timer, {:safe, player}, @safe_ms}]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:swap, player, trap}, _data, ctx) do
    up = for {copy, _lopp} <- copies(ctx, player, trap), do: {:creation_effects_end, copy}
    up ++ hide(ctx, player, trap)
  end

  # Side by side, as they stood.
  def on_timer({:run, player, trap}, _data, ctx) do
    with %{position: {x, _, z} = at} <- Context.creature(ctx, trap), [_ | _] = way <- way(at) do
      for {copy, %{position: {lx, _, lz}}} <- copies(ctx, player, trap) do
        {:move_path, copy, for({px, py, pz} <- way, do: {px + lx - x, py, pz + lz - z}),
         @run_speed}
      end
    else
      _ -> :ok
    end
  end

  def on_timer({:gone, player, trap}, _data, ctx), do: take_away(ctx, player, trap)

  # Used again meanwhile, or not over yet: the Lopps wait for the trap.
  def on_timer({:back, player, trap}, _data, ctx) do
    case Context.use_expires_in(ctx, player, trap) do
      nil -> show(ctx, player, trap)
      left -> [{:timer, {:back, player, trap}, left + @back_ms}]
    end
  end

  def on_timer({:safe, player}, _data, ctx) do
    if waiting?(ctx, player), do: [{:advance_objective, player, @wait_step, 1}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped: the traps are whole again, with their Lopps in them. (Achieved or handed in, they come back in their time.)
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx)
      when new not in [@accepted, @achieved, @completed] do
    for %{guid: trap} <- traps(ctx),
        action <-
          for(name <- [:swap, :run, :gone, :back], do: {:cancel_timer, {name, player, trap}}) ++
            take_away(ctx, player, trap) ++ show(ctx, player, trap),
        do: action
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Who comes back finds the traps they broke gone still (the zone would show a used unit again on entry, and this one
  # without its Lopp), and the wait begun again.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    broken =
      for %{guid: trap} <- traps(ctx),
          left = Context.use_expires_in(ctx, player, trap),
          action <- [
            {:hide_from, player, trap},
            {:timer, {:back, player, trap}, left + @back_ms}
            | hide(ctx, player, trap)
          ],
          do: action

    if waiting?(ctx, player),
      do: [{:timer, {:safe, player}, @safe_ms} | broken],
      else: broken
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp waiting?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      match?([_, @count, 0], Context.quest_objectives(ctx, player, @quest))
  end

  defp traps(ctx), do: Enum.flat_map(@traps, &Context.living(ctx, &1))

  defp way({x, _, z}) do
    Enum.find_value(@ways, fn {{tx, tz}, way} ->
      if abs(tx - x) < 1.0 and abs(tz - z) < 1.0, do: way
    end)
  end

  # Everybody's Lopps in the trap, always in the same order.
  defp lopps_in(ctx, trap) when is_integer(trap),
    do: with(%{} = unit <- Context.creature(ctx, trap), do: lopps_in(ctx, unit)) || []

  defp lopps_in(ctx, %{position: at}) do
    ctx
    |> Context.creatures_in_range(at, @in_trap)
    |> Enum.filter(&(&1.creature_id in @lopps and Context.own_player(ctx, &1.guid) == nil))
    |> Enum.sort_by(& &1.guid)
  end

  defp freed?(ctx, player, trap, [first | _]) do
    Context.spawned(ctx, {:lopp, player, trap, 0}) != [] or
      Context.hidden_from?(ctx, player, first.guid)
  end

  # The trap dies of its use, for the player alone: the client's own death of it is the burst of the recordings.
  defp burst(player, trap), do: [{:keep_used, player, trap}, {:spent, player, trap, :dies}]

  # A copy of the player's own takes each Lopp's place; the first of them speaks.
  defp free(player, trap, lopps) do
    spawns =
      for {lopp, i} <- Enum.with_index(lopps),
          tag = {:lopp, player, trap, i},
          action <- [
            {:spawn, lopp.creature_id, lopp.position,
             %{
               tag: tag,
               only_for: player,
               yaw: elem(lopp.rotation, 0),
               display_info: lopp.display_info,
               faction: lopp.faction,
               level: lopp.level,
               keep_height: true
             }},
            {:set_flags, {:spawned, tag}, %{passive: true}}
          ],
          do: action

    spawns ++ [{:say, {:spawned, {:lopp, player, trap, 0}}, {:text_id, Enum.random(@lines)}}]
  end

  # The player's own Lopps of the trap that are there, each with the one whose place it took.
  defp copies(ctx, player, trap) do
    for {lopp, i} <- Enum.with_index(lopps_in(ctx, trap)),
        tag = {:lopp, player, trap, i},
        Context.spawned(ctx, tag) != [],
        do: {{:spawned, tag}, lopp}
  end

  # The Lopps freed from the trap go, and with them what is left of it in the client: it is sent anew, whole, later.
  defp take_away(ctx, player, trap) do
    case copies(ctx, player, trap) do
      [] -> []
      copies -> [{:hide_from, player, trap} | for({copy, _lopp} <- copies, do: {:despawn, copy})]
    end
  end

  defp hide(ctx, player, trap),
    do: for(lopp <- lopps_in(ctx, trap), do: {:hide_from, player, lopp.guid})

  # The trap as well: once burst, and for who came back meanwhile, it is this script's to show.
  defp show(ctx, player, trap),
    do:
      for(unit <- [trap | Enum.map(lopps_in(ctx, trap), & &1.guid)], do: {:show_to, player, unit})
end
