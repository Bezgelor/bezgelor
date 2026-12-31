defmodule BezgelorWorld.Scripts.ExplosiveMammodin do
  @moduledoc """
  "Explosive Mammodin" (Quest2 5444, Deradune, Spearclaw Post; GitHub #1215): "Speak with Engineer Biba at
  Spearclaw Post to take control of a mammodin" (QuestObjective 8008), then "Kill Poachers in Bloodfire
  Savannah" (8010, 7). The talk counted and gave no mammodin, so the poachers were killed by hand.

  From the client tables:

    * the mammodin: Creature2 25121 "Q5444 - Explosive Mammodin Vehicle", UnitVehicle 352, one pilot seat;
    * its bar: ActionBarShortcutSet 201, one button, Spell4 30450 "Q5444 - Trigger Explosives" ("Trigger the
      explosives on the mammodin!", 8 s cooldown), whose only effect is a signal to retail's script and whose
      cast group (TargetGroup 2410) is the mammodin: 25121 and 23212;
    * the blast: Spell4 31490 "Q5444 - Gib Explosion", cast by the mammodin: 2 s, a circle of 20 m, twice the
      target's maximum health, on TargetGroup 11056 alone, the poachers the step counts (its own group, 2451,
      has the same members); it puts the pilot off (its Disembark row).

  Creatures leave the pilot alone until the ride ends (`Zone.Mounts.aggro_immune?/1`), as the AggroImmune row of "Piloting
  Mammodin - Player Aggro & Damage Immune" (77134) has it.

  So a talk with Biba seats a player whose step is open on a mammodin with that bar (`Zone.Mounts.vehicle_bar/1`).
  The button puts the player down and leaves the mammodin (23212) where it was, which casts the blast; the
  poachers in the circle at its end are killed by the player, and the mammodin is gone. A kill by hand counts
  as before.

  Designed or not built (docs/design/designed-values.md, "Explosive Mammodin"): the pilot gets off as the button
  is pressed, not after the blast; what hits the pilot hurts them (77134 would keep damage off as well, until it is
  removed: it would have to come off at every way down); and other mammodin do not slow it ("Avoid other Stonetusk
  mammodin", the optional 8586; 34641).
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Script.Context

  @quest 5444
  @accepted 1
  # "Kill Poachers in Bloodfire Savannah" (8010), by index.
  @poachers_index 1
  @poachers_needed 7

  @biba 10_749
  @mammodin 25_121
  # The other member of the button's cast group: the mammodin as a unit that no one can board.
  @standing_mammodin 23_212

  @blast 31_490
  @blast_ms 2_000
  @blast_radius 20.0
  # The blast's damage: twice the target's maximum health (its effect's parameter, TargetMaxHealth).
  @blast_health 2
  # The members of TargetGroup 11056 (and of the step's 2451): groups 2452 and 9152.
  @poacher_groups [2452, 9152]

  # Designed: how long the mammodin stands after the blast, for the client to play it.
  @gone_ms 500

  def mammodin, do: @mammodin
  def blast_ms, do: @blast_ms

  @doc "Is Creature2 `creature_id` one of the poachers the blast kills?"
  def poacher?(creature_id),
    do: Enum.any?(Relations.target_groups(creature_id), &(&1 in @poacher_groups))

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @biba}, _kind, ctx) do
    if poachers_left?(ctx, player) and Context.mounted(ctx, player) != @mammodin,
      do: [{:dismount, player}, {:mount, player, @mammodin}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The button: the mammodin stands where its pilot left it, and blows up.
  @impl true
  def on_signal(:mammodin_trigger, player, ctx) do
    with @mammodin <- Context.mounted(ctx, player),
         %{position: at, rotation: rotation} <- Context.player(ctx, player) do
      tag = {:mammodin, player}

      [
        {:dismount, player},
        {:spawn, @standing_mammodin, at, tag: tag, yaw: elem(rotation, 0)},
        {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
        {:cast, {:spawned, tag}, @blast, :self, visual_only: true},
        {:timer, {:blast, player}, @blast_ms, at}
      ]
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:blast, player}, at, ctx) do
    for(
      %{guid: guid, creature_id: id, alive?: true, max_health: health} <-
        Context.creatures_in_range(ctx, at, @blast_radius),
      poacher?(id),
      do: {:hurt, guid, @blast_health * health, player}
    ) ++ [{:timer, {:gone, player}, @gone_ms}]
  end

  def on_timer({:gone, player}, _data, _ctx), do: [{:despawn, {:spawned, {:mammodin, player}}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The quest given up from the saddle: the mammodin goes.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new != @accepted do
    if Context.mounted(ctx, player) == @mammodin, do: [{:dismount, player}], else: :ok
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  defp poachers_left?(ctx, player) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         progress when is_list(progress) <- Context.quest_objectives(ctx, player, @quest),
         killed when is_integer(killed) <- Enum.at(progress, @poachers_index) do
      killed < @poachers_needed
    else
      _ -> false
    end
  end

  defmodule Trigger do
    @moduledoc "\"Trigger Explosives\" (30450), told to the quest's map script (`BezgelorWorld.Scripts.ExplosiveMammodin`)."
    use BezgelorWorld.Script, spell: 30_450

    @impl true
    def on_cast(player, _spell4_id, _targets, _ctx),
      do: [{:signal, :map, :mammodin_trigger, player}]
  end
end
