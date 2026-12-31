defmodule BezgelorWorld.Scripts.AutomatedDemolition do
  @moduledoc """
  "Use the Demolition Bot inside First Strike Mine to destroy Loftite Formations" (Automated
  Demolition 4771, QuestObjective 6603, three of them; Algoroc): what the quest's item sets off.
  The Demolition Bot (Item2 12452, usable while 4771 is in the log) casts Spell4 26699 "Q4771 -
  Automated Demolition Bot - Summon Spell", a 1.5 s cast whose only effect is a RavelSignal
  (signal 6322) to retail's server script, which we do not have: the bot never came and the
  objective stayed at 0/3 (player reports 1118, 1302, 1304, 1318).

  What the client tables give (derived): the objective counts the activation of a unit of its
  TargetGroup 7564, the Loftite Formations (Creature2 17581, eight captured spawns in the mine,
  each with its own QuestChecklistIdx); the bot is Creature2 17573 "Q4771 - Demolition Bot - Quest
  Object" (Demolitionbot, faction 219, no spawn: retail summoned it). Its charge, Spell4 26701
  "Q4771 - Demolish - PBAE", knocks back and damages everything around it, so it is not cast here.

  The sequence (designed where the tables are silent; docs/design/designed-values.md, "Quest
  abilities"):

    1. the cast goes off within 10 m of a Loftite Formation that counts for the player: the bot
       appears beside it, between it and the player, facing it;
    2. 2 s later the formation counts (`{:use_unit, ...}`: the objective's credit, once per
       formation, with its checklist bit; the quest log's own record says which have counted, so a
       formation counts again once that runs out, after its respawn time, and when the quest is
       abandoned and taken again);
    3. 1.5 s after that the bot goes.

  A cast with no formation in reach calls no bot, and a chat line tells the player why (GitHub #1724: a use 15 m
  from the nearest formation did nothing and said nothing): none within 10 m, or only ones their bot has already
  destroyed. With the three done (the quest Achieved) it says nothing. Logs `[Script] Automated Demolition`.
  """
  use BezgelorWorld.Script, spell: 26_699

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit

  @quest 4_771
  @bot 17_573
  @formation 17_581

  # Designed: how near a formation the cast must be, where the bot stands, the beats.
  @reach 10.0
  @stand_off 2.5
  @work_ms 2_000
  @leave_ms 1_500

  @doc "How near (metres) a Loftite Formation the bot must be called."
  def reach, do: @reach

  @impl true
  def on_cast(player, _spell4_id, _targets, ctx) do
    quest_state = Context.quest_state(ctx, player, @quest)

    with state when state in [1, 2] <- quest_state,
         %{position: from} <- Context.player(ctx, player),
         {:ok, %{guid: unit, position: at}} <- nearest(ctx, from, player) do
      tag = {:bot, player, unit}
      spot = toward(at, from, @stand_off)

      [
        {:spawn, @bot, spot, tag: tag, yaw: BossKit.yaw_toward(spot, at)},
        {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, stationary: true}},
        {:auto_attack, {:spawned, tag}, false},
        {:timer, {:demolish, tag}, @work_ms, %{player: player, unit: unit, tag: tag}}
      ]
    else
      {:none, why} when quest_state == 1 -> [{:packet, player, ServerChat.system(told(why))}]
      _ -> :ok
    end
  end

  @impl true
  def on_timer({:demolish, _}, %{player: player, unit: unit, tag: tag} = data, _ctx) do
    [
      {:use_unit, player, unit},
      {:log, :info,
       "[Script] Automated Demolition: #{player}'s bot destroyed Loftite Formation #{unit}"},
      {:timer, {:leave, tag}, @leave_ms, data}
    ]
  end

  def on_timer({:leave, _}, %{tag: tag}, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer(_name, _data, _ctx), do: :ok

  # The nearest Loftite Formation within reach that still counts for this player, or why there is none: no formation
  # in reach (`:far`), or only ones that have counted (`:destroyed`).
  defp nearest(ctx, from, player) do
    near =
      ctx
      |> Context.creatures(@formation)
      |> Enum.map(&{Context.distance(&1.position, from), &1})
      |> Enum.filter(fn {d, _} -> d <= @reach end)

    near
    |> Enum.reject(fn {_, f} -> Context.quest_unit_counted?(ctx, player, f.guid) end)
    |> Enum.min_by(fn {d, _} -> d end, fn -> nil end)
    |> case do
      {_, formation} -> {:ok, formation}
      nil when near == [] -> {:none, :far}
      nil -> {:none, :destroyed}
    end
  end

  defp told(:far),
    do:
      "The Demolition Bot needs a Loftite Formation within #{round(@reach)} m. Move closer to one and use it again."

  defp told(:destroyed),
    do:
      "The Demolition Bot has already destroyed the Loftite Formation here. Use it near another one."

  # The point `distance` from `at` toward `from` (on the ground of `at`).
  defp toward({ax, ay, az}, {fx, _fy, fz}, distance) do
    dx = fx - ax
    dz = fz - az
    length = :math.sqrt(dx * dx + dz * dz)
    {ux, uz} = if length < 0.01, do: {1.0, 0.0}, else: {dx / length, dz / length}
    {ax + ux * distance, ay, az + uz * distance}
  end
end
