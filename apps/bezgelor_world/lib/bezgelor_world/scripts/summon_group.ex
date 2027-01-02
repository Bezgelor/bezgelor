defmodule BezgelorWorld.Scripts.SummonGroup do
  @moduledoc """
  The path ability "Summon Group" (Spell4Base 46803, Spell4 69692, 69715 and 69716; GitHub #3128): "Gives all members
  of your group the option to teleport to your current location. They must be on the same continent as you. Cannot be
  used in combat. Cooldown is reduced if nobody uses the teleport." (text 566316).

  The spell's one effect row is a Fluff, so its cast did nothing to the group. The client has the two spells its text
  speaks of, and no table links them to it:

    * Spell4 69685 "Teleport to Scientist" (castMethod 5, ClientSideInteraction 1077: a yes/no window of 30 s, text
      566350, "Teleport to your group member?"), which each member casts on itself: its start opens the window;
    * Spell4 69697 "Summon Group Cooldown Reset": ModifySpellCooldown sets Spell4Base 46803's cooldown to 60 s.

  When the cast is done every other member of the caster's group who is alive on the same map is asked. A yes takes that
  member to where the caster stood at that moment; when nobody has come once all have answered, or the window's time
  is over, the caster's cooldown drops to the minute. Who may cast it and where is the spell's own prerequisites
  (29441, 29332).

  The text's "Cannot be used in combat" holds to the end of the cast: a caster whom a fight has reached by then asks
  nobody, and has the short cooldown as if nobody had come. (The moment is ours: the press is refused in combat by the
  spell's own conditions, and the cast then takes 10 to 20 s.)

  Designed (docs/design/designed-values.md, "Summon Group"): the place is where the caster stood when the cast ended; a
  member who is already looking at such a window, dead or on a taxi is not asked; and a yes counts only from a member
  who is alive, out of combat, not on a taxi and still in the caster's group, and not while a boss of the instance
  fights, so a yes brings nobody past the door of a fight that has begun. A member asked by a second caster (a death
  or a stun closes the window without an answer) no longer answers the first. A member whose window is not open a second
  after the cast (stunned at that moment, or gone from the map) is not waited for.
  """
  use BezgelorWorld.Script, spell: [69_692, 69_715, 69_716]

  alias BezgelorData.Store
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.ClientSideInteractions

  @question 69_685
  @cooldown_reset 69_697
  # When to look which of the asked have the window open: the cast that opens it has long run by then. Designed.
  @opened_ms 1_000

  # State: the caster's guid => `%{caster: character id, asked: guids still to answer, place: location, used?: boolean}`.
  @impl true
  def on_cast(guid, _spell4_id, _targets, ctx) do
    case Context.player(ctx, guid) do
      nil ->
        :ok

      caster ->
        place = %{world_id: ctx.world_id, position: caster.position, rotation: caster.rotation}
        members = if Context.in_combat?(ctx, guid), do: [], else: asked(ctx, caster)
        summon = %{caster: caster.character_id, asked: members, place: place, used?: false}

        settle(guid, summon, summons(ctx), [
          {:signal, {:spell, __MODULE__}, :asked, {guid, members}},
          {:timer, {:answers, guid}, answer_ms()},
          {:timer, {:opened, guid}, @opened_ms}
          | Enum.map(members, &{:apply_aura, &1, @question})
        ])
    end
  end

  @impl true
  def on_interaction_answer(member, @question, answer, ctx) do
    summons = summons(ctx)

    case Enum.find(summons, fn {_, summon} -> member in summon.asked end) do
      {guid, summon} ->
        comes? = answer == :succeeded and may_come?(ctx, summon, member)
        summon = %{answered(summon, [member]) | used?: summon.used? or comes?}

        settle(
          guid,
          summon,
          summons,
          if(comes?, do: [{:teleport, member, summon.place}], else: [])
        )

      nil ->
        :ok
    end
  end

  def on_interaction_answer(_member, _spell4_id, _answer, _ctx), do: :ok

  # `guid` has asked `members` (each rank of the ability is a script with a state of its own, so all are told): whoever
  # else still waited for one of them no longer does.
  @impl true
  def on_signal(:asked, {guid, members}, ctx) do
    for {other, summon} <- summons(ctx),
        other != guid,
        Enum.any?(summon.asked, &(&1 in members)),
        reduce: {[], summons(ctx)} do
      {actions, summons} -> settle(other, answered(summon, members), summons, actions)
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:answers, guid}, _data, ctx) do
    case summons(ctx) do
      %{^guid => summon} = summons -> settle(guid, %{summon | asked: []}, summons, [])
      _ -> :ok
    end
  end

  def on_timer({:opened, guid}, _data, ctx) do
    case summons(ctx) do
      %{^guid => summon} = summons ->
        closed = Enum.reject(summon.asked, &Context.interaction_open?(ctx, &1, @question))
        settle(guid, answered(summon, closed), summons, [])

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc "How long the members have to answer, in ms: the window's own time limit."
  def answer_ms do
    {:ok, spell4} = Store.get(:spells, @question)
    ClientSideInteractions.time_limit(spell4)
  end

  # Nobody is left to answer: the summon is over, and unused it gives the caster the short cooldown.
  defp settle(guid, %{asked: []} = summon, summons, actions) do
    reset = if summon.used?, do: [], else: [{:apply_aura, guid, @cooldown_reset}]
    timers = [{:cancel_timer, {:answers, guid}}, {:cancel_timer, {:opened, guid}}]
    {actions ++ reset ++ timers, Map.delete(summons, guid)}
  end

  defp settle(guid, summon, summons, actions), do: {actions, Map.put(summons, guid, summon)}

  defp answered(summon, members), do: %{summon | asked: summon.asked -- members}

  defp summons(ctx), do: state(ctx) || %{}

  # A zone instance is one map, so a member on another continent (or in another instance) is not among its players.
  defp asked(ctx, caster) do
    members = Manager.members(caster.character_id)

    for %{alive?: true} = player <- players(ctx),
        player.guid != caster.guid,
        player.character_id in members,
        Context.riding(ctx, player.guid) == nil,
        not Context.interaction_open?(ctx, player.guid, @question),
        do: player.guid
  end

  # The group is read by the caster's character, so the rule is the same when the caster has left the map.
  defp may_come?(ctx, summon, guid) do
    with %{alive?: true, character_id: id} <- Context.player(ctx, guid),
         nil <- Context.riding(ctx, guid),
         false <- Context.in_combat?(ctx, guid),
         false <- Context.encounter_running?(ctx) do
      id in Manager.members(summon.caster)
    else
      _ -> false
    end
  end
end
