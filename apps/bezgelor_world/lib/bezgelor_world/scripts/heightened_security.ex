defmodule BezgelorWorld.Scripts.HeightenedSecurity do
  @moduledoc """
  "Heightened Security" (Quest2 6607, Ellevar, Dominion; GitHub #4983): what a Lightreach Defense Turret (30470) brings when a
  player on the quest activates it. Its activate spell (34282) has an Activate effect and nothing that names an attacker.

  A retail recording shows four of them (Ghost Ravenstorm, https://www.youtube.com/watch?v=jI__2rhHVUw&t=790):

    * **The attackers.** Each turret brings two Highland Stalkers and a Highland Howler, which run at the player from about 10 m.
      The Stalker is 52559 ("Ellevar - T1E1 Q6607 - D2 cluster"), which has no spawn in the world. The Howler is level 7 with
      the health of a Stalker of that level, so it is 35562 (difficulty 2, like 52559), not the world's 30259 (difficulty 4).
      Both are in the kill step's TargetGroup 7541. The fourth turret brings them too, as its step is done.
    * **The turret.** It shoots from about 3 s after it is up, at the Howler first. One shot took 133 health. It stays before the
      player who used it, and is not offered to them again until its use counts again (its spawn's respawn time, 300 s) or
      they drop the quest.

  Designed (docs/design/designed-values.md, "Heightened Security's turrets"): the pace of the shots, their spell, who is shot at
  after the Howler, where exactly the attackers come from and how long those whom nobody fights stay.

  A creature's own AI fights players only, so the turret's shot is a cast for show and its health loss is this script's. The
  loss is in the player's name: they have the kill, as in the recording.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorProtocol.Packets.World.{ServerUnitEnteredCombat, ServerUnitInUse}
  alias BezgelorWorld.Script.Context

  @quest 6607
  # Accepted, or Achieved by this very use.
  @on_quest [1, 2]
  @turret 30_470
  @stalker 52_559
  @howler 35_562

  @from 10.0
  # Between two attackers, seen from the turret (radians): 3.5 m apart.
  @apart 0.35
  @come_ms 1_000
  @first_shot_ms 3_000
  @shot_ms 2_000
  @shot_damage 133
  # "[AUTO-ATTACK](ct) Turret - Auto-Attack - Tier 1", and its range.
  @shot 23_121
  @range 20.0
  @idle_ms 30_000
  # The turrets' respawn time, the spawn importer's placeholder.
  @used_ms 300_000

  @doc "The attackers of one turret: Creature2 ids and what they are spawned with (the recording's Stalkers are all level 6)."
  def attackers, do: [{@stalker, %{level: 6}}, {@howler, %{}}, {@stalker, %{level: 6}}]

  @doc "The health a shot of the turret takes."
  def shot_damage, do: @shot_damage

  @doc "How long attackers whom nobody fights stay (ms)."
  def idle_ms, do: @idle_ms

  @doc """
  Where the attackers of a turret at `turret` come from, in the order of `attackers/0`: `from` metres from it, on the side where
  the player who activated it stands.
  """
  def places({tx, ty, tz}, {px, _, pz}) do
    middle = :math.atan2(pz - tz, px - tx)

    for n <- -1..1 do
      angle = middle + n * @apart
      {tx + @from * :math.cos(angle), ty, tz + @from * :math.sin(angle)}
    end
  end

  # The turrets in use, `{turret, player}`.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @turret, guid: turret}, :activate, ctx) do
    used = Context.state(ctx)

    if Context.quest_state(ctx, player, @quest) in @on_quest and
         not MapSet.member?(used, {turret, player}) do
      {[
         {:keep_used, player, turret},
         in_use(turret, player, true),
         up(turret, player, true),
         {:timer, {:come, turret, player}, @come_ms},
         {:timer, {:free, turret, player}, @used_ms}
       ], MapSet.put(used, {turret, player})}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:come, turret, player}, _data, ctx) do
    with %{position: at} <- Context.creature(ctx, turret),
         %{position: stands} <- Context.player(ctx, player) do
      tag = {turret, player}

      spawns =
        for {{id, opts}, place} <- Enum.zip(attackers(), places(at, stands)),
            do: {:spawn, id, place, Map.merge(opts, %{tag: tag, ground: true})}

      spawns ++
        [
          {:engage, {:spawned, tag}, player},
          {:timer, {:shoot, turret, player}, @first_shot_ms - @come_ms},
          {:timer, {:idle, turret, player}, @idle_ms}
        ]
    else
      _ -> :ok
    end
  end

  # As long as one of them lives.
  def on_timer({:shoot, turret, player} = timer, _data, ctx) do
    case living(ctx, {turret, player}) do
      [] ->
        :ok

      attackers ->
        shot(Context.creature(ctx, turret), attackers, player) ++ [{:timer, timer, @shot_ms}]
    end
  end

  def on_timer({:idle, turret, player} = timer, _data, ctx) do
    {fighting, idle} = ctx |> living({turret, player}) |> Enum.split_with(& &1.in_combat?)

    for(one <- idle, do: {:despawn, one.guid}) ++
      if(fighting == [], do: [], else: [{:timer, timer, @idle_ms}])
  end

  def on_timer({:free, turret, player}, _data, ctx),
    do: free(Context.state(ctx), [{turret, player}])

  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped: the turrets are the player's to use again at once.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, nil, _old, ctx) do
    used = Context.state(ctx)
    free(used, Enum.filter(used, &match?({_turret, ^player}, &1)))
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  defp free(used, turrets) do
    actions =
      for {turret, player} <- turrets,
          action <- [
            {:cancel_timer, {:free, turret, player}},
            in_use(turret, player, false),
            up(turret, player, false),
            {:show_to, player, turret}
          ],
          do: action

    {actions, MapSet.difference(used, MapSet.new(turrets))}
  end

  # Out of combat the client folds the guns down between two shots (a client test); the recording's stay up.
  defp up(turret, player, up?),
    do: {:packet, player, %ServerUnitEnteredCombat{unit_id: turret, in_combat: up?}}

  defp in_use(turret, player, in_use?),
    do: {:packet, player, %ServerUnitInUse{unit_id: turret, in_use: in_use?}}

  @doc "Whom the turret at `at` shoots: of the attackers in a fight and in its range the Howler, else the nearest. Or nil."
  def target(at, attackers) do
    attackers
    |> Enum.filter(&(&1.in_combat? and Context.distance(&1.position, at) <= @range))
    |> Enum.min_by(&{&1.creature_id != @howler, Context.distance(&1.position, at)}, fn -> nil end)
  end

  defp shot(%{guid: turret, position: at}, attackers, player) do
    case target(at, attackers) do
      nil ->
        []

      %{guid: unit} ->
        [
          {:cast, turret, @shot, unit, visual_only: true, visual_target: true},
          {:hurt, unit, @shot_damage, player}
        ]
    end
  end

  defp shot(nil, _attackers, _player), do: []

  defp living(ctx, tag) do
    for guid <- Context.spawned(ctx, tag),
        %{alive?: true} = one <- [Context.creature(ctx, guid)],
        do: one
  end
end
