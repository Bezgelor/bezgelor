defmodule BezgelorWorld.Scripts.CrashedShipPods do
  @moduledoc """
  The cryo pods of "Freedom" (Exile 8097, Dominion 7683) in the crashed ships' cryo halls: somebody comes out of an opened
  one. A recording of the live game (https://www.youtube.com/watch?v=O73R1erF2sA&t=1420, an Exile) shows two:

    * using an upright pod, "MOUNTED CRYO POD OPENING. STAND CLEAR." (LocalizedText 550884) comes at once, in the
      Datachron's channel and in a bubble, and the lid opens for good;
    * 5 s later an Exile Trooper stands on its ramp and says one of the lines the client has for them (466461 to 466472),
      or an infested one stands there and attacks.

  A pod answers a player once, until its respawn time is over. Who comes is drawn anew for each use, one in two an enemy:
  designed, as is how long a freed one stays, and that an enemy nobody fights goes after a minute
  (docs/design/designed-values.md, "Aboard the crashed ships"). The Dominion's legionnaires speak by their own
  Creature2ActionSet (2603); no line of theirs is known. The kinds are the ships' own Creature2 rows.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Script.Context

  # QuestState: accepted, and achieved (the last pod's use is counted before this hears of it).
  @on_quest [1, 2]
  @completed 3
  @opening 550_884
  # ChatChannelType Datachron.
  @datachron 23
  @out_ms 5_000
  @stays_ms 10_000
  # An enemy nobody fights any more goes after this.
  @enemy_stays_ms 60_000
  # The pods' respawn time: a player's use of one is forgotten then.
  @again_ms 60_000
  # Where they stand, {ahead of the pod, to its right} (m): past the end of an upright pod's ramp, and beside a lying one.
  # Jabbithole's users saw a trooper within 1.1 m of that place at each of the nine upright pods, and 1.3 m from it on
  # average at the six lying ones.
  @beside_upright {4.5, 0.0}
  @beside_lying {2.0, 3.0}
  @enemy_share 0.5

  @aurin_lines [466_461, 466_462, 466_463, 466_464, 466_465]
  @human_lines [466_467, 466_468, 466_469, 466_470, 466_471, 466_472]

  @ships [
    %{
      quest: 8097,
      upright: 58_526,
      lying: 40_491,
      freed: [
        {40_483, @aurin_lines},
        {40_484, @aurin_lines},
        {40_485, @human_lines},
        {40_486, @human_lines}
      ],
      corrupted: [46_463, 46_467]
    },
    %{
      quest: 7683,
      upright: 50_579,
      lying: 37_856,
      freed: [{38_694, []}, {38_695, []}, {50_648, []}, {50_650, []}],
      corrupted: [46_465, 46_468]
    }
  ]
  @pods for ship <- @ships, pod <- [ship.upright, ship.lying], into: %{}, do: {pod, ship}

  @quests for ship <- @ships, do: ship.quest

  @doc "The two ships: the quest, its pods, who is freed (with their lines) and who attacks."
  def ships, do: @ships

  @doc "How long after a pod is used somebody comes out (ms)."
  def out_ms, do: @out_ms

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: id} = pod, kind, ctx)
      when is_map_key(@pods, id) and kind in [:activate, :plain] do
    ship = @pods[id]
    used = used(ctx)

    if Context.quest_state(ctx, guid, ship.quest) in @on_quest and not is_map_key(used, {guid, pod.guid}) do
      use = {guid, pod.guid, Context.now(ctx)}
      line = if id == ship.upright, do: opening(guid, pod), else: []

      # (Used up it would go, and the closed prop of the map would show in its place: the recording's pods stay open.)
      {line ++
         [
           {:keep_used, guid, pod.guid},
           in_use(guid, pod.guid, true),
           {:timer, {:again, guid, pod.guid}, @again_ms, nil},
           {:timer, {:out, use}, @out_ms, {id, beside(pod, id == ship.upright), yaw(pod)}}
         ], Map.put(used, {guid, pod.guid}, use)}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp opening(guid, pod) do
    case BezgelorData.get_text(@opening) do
      {:ok, text} -> [{:packet, guid, %ServerChat{channel_type: @datachron, text: text, unit_id: pod.guid}}]
      _ -> []
    end
  end

  # Handed in or dropped: the pods are the player's to open again. Dropped, who came out for them goes too.
  @impl true
  def on_quest_state_change(%{guid: guid}, quest, new, _old, ctx) when quest in @quests and new not in @on_quest do
    mine = for {{^guid, pod}, use} <- used(ctx), do: {pod, use}
    out = if new == @completed, do: [], else: Enum.flat_map(mine, fn {_pod, use} -> take_back(use) end)

    {Enum.flat_map(mine, fn {pod, _use} -> [{:cancel_timer, {:again, guid, pod}}, in_use(guid, pod, false)] end) ++ out,
     Map.reject(used(ctx), &match?({{^guid, _pod}, _use}, &1))}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # By the use: two players at one pod each get somebody.
  @impl true
  def on_timer({:out, {player, _pod, _at} = use}, {id, at, yaw}, _ctx) do
    ship = @pods[id]
    tag = {:from_pod, use}

    if :rand.uniform() < @enemy_share do
      [
        {:spawn, Enum.random(ship.corrupted), at, %{tag: tag, yaw: yaw}},
        {:engage, {:spawned, tag}, player},
        {:timer, {:idle, use}, @enemy_stays_ms, tag}
      ]
    else
      {creature, lines} = Enum.random(ship.freed)
      said = for line <- Enum.take_random(lines, 1), do: {:say, {:spawned, tag}, {:text_id, line}}

      [{:spawn, creature, at, %{tag: tag, yaw: yaw}}] ++
        said ++ [{:timer, {:gone, use}, @stays_ms, tag}]
    end
  end

  def on_timer({:gone, _use}, tag, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:idle, _use} = name, tag, ctx) do
    living = for guid <- Context.spawned(ctx, tag), %{alive?: true} = unit <- [Context.creature(ctx, guid)], do: unit

    cond do
      living == [] -> :ok
      Enum.any?(living, & &1.in_combat?) -> [{:timer, name, @enemy_stays_ms, tag}]
      true -> for unit <- living, do: {:despawn, unit.guid}
    end
  end

  def on_timer({:again, player, pod}, _data, ctx),
    do: {[in_use(player, pod, false)], Map.delete(used(ctx), {player, pod})}

  def on_timer(_name, _data, _ctx), do: :ok

  # The pods each player has opened, until their respawn time is over: `%{{player, pod} => use}`.
  defp used(ctx), do: Context.state(ctx) || %{}

  defp take_back(use) do
    for(name <- [:out, :gone, :idle], do: {:cancel_timer, {name, use}}) ++ [{:despawn, {:spawned, {:from_pod, use}}}]
  end

  defp in_use(player, pod, used?), do: {:packet, player, %ServerUnitInUse{unit_id: pod, in_use: used?}}

  defp beside(%{position: {x, y, z}} = pod, upright?) do
    yaw = yaw(pod)
    {ahead, right} = if upright?, do: @beside_upright, else: @beside_lying
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {x - sin * ahead + cos * right, y, z - cos * ahead - sin * right}
  end

  defp yaw(%{rotation: {yaw, _, _}}), do: yaw
  defp yaw(%{rotation: [yaw | _]}), do: yaw
  defp yaw(_), do: 0.0
end
