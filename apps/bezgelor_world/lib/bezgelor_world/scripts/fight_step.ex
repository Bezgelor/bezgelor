defmodule BezgelorWorld.Scripts.FightStep do
  @moduledoc """
  The units a quest first has the player check on and then kill (`BezgelorWorld.Quest.ObjectiveRules.fight_steps/0`):
  Trilius Pates ("Check on Trilius Pates", Light at the End 7674, GitHub #3150), Moris Dustland (its Exile twin 8130),
  the corrupted Furlo Gre (Viral Antibodies 9006) and Lucy Lazarin (its Exile twin Contamination 8997).

  Such a unit becomes aware of the player: once it fights, whoever is within its reach has done the step. The client
  has the spell for it, "Aware - Grimvault - Tract 1 - Q7674/Q8130" (Spell4 72671, an aura over a circle of 10 m,
  TelegraphDamage 2435, whose one effect besides its look is a signal to the server's script) and "Lucy Aware -
  Grimvault - Tract 3 - Q8997/9006" (69950, 8 m). Three recordings on the retail servers (youtube ruuZRgLYlWQ 15:15 to
  15:47, JKVI6a_HhBw 5:45 to 6:02, ZzX0FcLbWio 36:36 to 37:02) show the step done 0.5 to 1 s after the fight begins;
  one death then does the next step. In these he noticed the player first. In a fourth, of the corrupted Furlo Gre
  (xZeLIMBL320, 2:17:18 to 2:17:43), the player shot first, from the far end of Quick Draw's telegraph (43468, 25 m),
  and the step is done with that hit: so whoever hits the unit has the step at once, from wherever they stand. A
  player who comes near later in the fight has it then. The quest's order holds (`{:advance_objective, ...}`).

  Such a unit can go for a player on its step as they come within 10 m, whatever their level, but not for one who is
  stealthed, behind the loading screen or immune to aggro: in ruuZRgLYlWQ (15:30) Trilius, level 46, goes for a player
  of level 50, whom a creature four levels lower leaves alone otherwise (`CreatureCombat.level_factor/2`). It looks
  only as a player comes into those 10 m: one who stays inside them is left to its ordinary notice.

  Trilius and Moris are held through their Divide and Conquer (57345), whose last phase comes 13.5 s after its start.
  The spell's own rows on them (136954 and 136955) last 10 s from the end of the 2 s cast bar; without the hold they
  would act again 5 s after the start. In ruuZRgLYlWQ Trilius goes under at 15:38 and is still there when he dies, at
  15:43.7: he can be hurt meanwhile.

  The lines are the client's (Creature2ActionText of the creature's row: 470 for Trilius, 978 for Furlo, 977 for Lucy,
  each with a chance of 100 %), Furlo's and Lucy's over a player they killed too (`FightStep.Victim`); Moris has none.
  """
  use BezgelorWorld.Script, creature: [39_407, 49_825, 54_406, 53_200], range: 10.0

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.Pets

  @aware_ms 600
  @look_ms 500
  # Trilius' and Moris' Divide and Conquer: its last phase comes 13.5 s after the cast's start (SpellPhase). The hold ends
  # with the cast, and after @under_ms at the latest.
  @divide 57_345
  @under_ms 14_000
  @reach %{39_407 => 10.0, 49_825 => 10.0, 54_406 => 8.0, 53_200 => 8.0}
  @lines %{
    39_407 => %{fight: 368_838, death: 368_842},
    54_406 => %{fight: 582_488, death: 582_487},
    53_200 => %{fight: 582_479, death: 582_480}
  }

  @impl true
  def on_enter_combat(_target, _ctx), do: [{:timer, :aware, @aware_ms}]

  # It becomes aware of who has its step open.
  @impl true
  def on_enter_range(%{guid: guid, faction: faction}, ctx) do
    with %{alive?: true, in_combat?: false, creature_id: unit, faction: own} <- Context.owner(ctx),
         :hostile <- Faction.disposition(own, faction),
         %{quest: quest, open: step} <- Map.get(ObjectiveRules.fight_steps(), unit),
         true <- open?(Context.quest_log(ctx, guid), quest, step) do
      # (a list: only one who is past the loading screen, not stealthed and not immune to aggro)
      [{:engage, :self, [guid]}]
    else
      _ -> :ok
    end
  end

  # Whoever hits it has checked on it, from however far, and with a pet or a bot too.
  @impl true
  def on_damaged(attacker, _amount, ctx) do
    attacker = Pets.owner(ctx.z, attacker) || attacker

    with %{creature_id: unit} <- Context.owner(ctx),
         %{quest: quest, open: step} <- Map.get(ObjectiveRules.fight_steps(), unit),
         true <- open?(Context.quest_log(ctx, attacker), quest, step) do
      [{:advance_objective, attacker, step, 1}]
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer(:aware, _data, ctx) do
    case Context.owner(ctx) do
      %{in_combat?: true} = owner -> line(owner, :fight) ++ look(owner, ctx)
      _ -> :ok
    end
  end

  def on_timer(:look, _data, ctx) do
    case Context.owner(ctx) do
      %{in_combat?: true} = owner -> look(owner, ctx)
      _ -> :ok
    end
  end

  def on_timer(:up, _data, _ctx), do: {[], %{under?: false}}
  def on_timer(_name, _data, _ctx), do: :ok

  # Divide and Conquer: he goes under with the end of the cast bar (phase 1, 2 s). It executes once a phase, the first at
  # the cast's start, the last 13.5 s after it; only the first starts the hold.
  @impl true
  def on_spell_hit(@divide, _hit, ctx) do
    if match?(%{under?: true}, state(ctx)),
      do: :ok,
      else: {[{:hold, :self, @under_ms}, {:timer, :up, @under_ms}], %{under?: true}}
  end

  def on_spell_hit(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_cast_completed(@divide, _hit, _ctx), do: up()
  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_interrupted(spell4_ids, _ctx), do: if(@divide in spell4_ids, do: up(), else: :ok)

  defp up, do: {[{:cancel_timer, :up}, {:hold, :self, 0}], %{under?: false}}

  @impl true
  def on_reset(_ctx), do: {[{:cancel_timer, :up}], %{under?: false}}

  @impl true
  def on_death(_killer, ctx) do
    {[{:cancel_timers} | ctx |> Context.owner() |> line(:death)], %{under?: false}}
  end

  # Whoever is near and has the step open; looked at again while the fight lasts.
  defp look(%{creature_id: unit, position: at}, ctx) do
    credit =
      with %{quest: quest, open: step} <- Map.get(ObjectiveRules.fight_steps(), unit) do
        for %{guid: guid} <- Context.players_in_range(ctx, at, @reach[unit]),
            open?(Context.quest_log(ctx, guid), quest, step),
            do: {:advance_objective, guid, step, 1}
      else
        _ -> []
      end

    credit ++ [{:timer, :look, @look_ms}]
  end

  # Is the quest accepted, and the step not done and next?
  defp open?(%{quests: quests}, quest_id, step) do
    with %{state: 1, objectives: progress} = quest <- quests[quest_id],
         {:ok, info} <- Info.get(quest_id),
         index when is_integer(index) <- Enum.find_index(info.objectives, &(&1.id == step)) do
      Enum.at(progress, index) == 0 and
        QuestLog.can_update?(quest, info, Enum.at(info.objectives, index), index)
    else
      _ -> false
    end
  end

  defp open?(_log, _quest_id, _step), do: false

  defp line(%{creature_id: unit}, moment) do
    case @lines do
      %{^unit => %{^moment => text_id}} -> [{:say, :self, {:text_id, text_id}}]
      _ -> []
    end
  end

  defp line(_owner, _moment), do: []
end

defmodule BezgelorWorld.Scripts.FightStep.Victim do
  @moduledoc """
  What a unit of `BezgelorWorld.Scripts.FightStep` says over a player it killed (Creature2ActionText, `OnKill`; the text of
  Trilius' row is empty).
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context

  @lines %{54_406 => 585_141, 53_200 => 585_140}

  @impl true
  def on_unit_death(%{type: :player}, killer, ctx) when is_integer(killer) do
    case Context.creature(ctx, killer) do
      %{creature_id: id} when is_map_key(@lines, id) -> [{:say, killer, {:text_id, @lines[id]}}]
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok
end
