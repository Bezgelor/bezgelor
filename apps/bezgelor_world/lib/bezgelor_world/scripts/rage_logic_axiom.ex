defmodule BezgelorWorld.Scripts.RageLogicAxiom do
  @moduledoc """
  Axiom's control room in Rage Logic (world 1627, public event 214), beside his kit in `rage-logic.json`:

    * **his entrance**: when the group has entered the room (objective 5107) each player sees `Cinematic.RageLogicBossIntro`, or
      skips it. Axiom is out of a player's sight meanwhile (the cinematic has its own), and attacks nobody before the last one is
      done. A player who is done may open the fight. Before the group has entered the room he cannot be hit: his death is the run's
      last step, which opens after that one;
    * **Smash N' Trash** (Spell4 43502): the blow brings metal down from the ceiling. The kit's cast signals it here; when the blow lands,
      Creature2 43815 "Falling Debris - Invisible Unit" stands at four of the nine places it was seen at and casts Falling Debris
      (43547: 1.5 s, 5 m, a fifth of the health of whoever stands there, and down for 2 s), and out of two of the heaps comes a
      Trash Crawler (43879 "Axiom Boss Add");
    * **the way home**: an Escape Pod (`Scripts.RageLogicExit`) shows its player `Cinematic.RageLogicDeparture`, then they leave.

  Derived: the units, the spells and the names that tie them together. Reference: the places and the crawlers' faction (the
  Jabbithole archive), when the two cinematics play (https://www.youtube.com/watch?v=FuS35KQq2RQ&t=751s and &t=815s). Guesses: how
  many places are hit, how many crawlers come and how many may be about at once, and that they come out of the debris.
  """
  use BezgelorWorld.Script, map: 1627

  alias BezgelorWorld.Cinematic.{RageLogicBossIntro, RageLogicDeparture}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Shiphand

  @event 214
  @control_room 5107
  @axiom [32_326, 69_099]
  @held %{passive: true, invulnerable: true, untargetable: true}

  # A player whose client never reports the end of a cinematic is through with it this long after it.
  @grace_ms 5_000

  @debris_unit 43_815
  @falling_debris 43_547
  @debris_places [
    {-187.0, -839.0, -58.0},
    {-186.0, -837.0, -92.0},
    {-191.0, -839.0, -77.0},
    {-178.0, -839.0, -67.0},
    {-187.0, -837.0, -33.0},
    {-209.0, -837.0, -89.0},
    {-160.0, -837.0, -63.0},
    {-214.0, -837.0, -63.0},
    {-205.0, -837.0, -42.0}
  ]
  @heaps 4
  # Smash N' Trash and Falling Debris: 1.5 s each.
  @blow_ms 1_500
  @fall_ms 1_500
  # (the metal lies there until its effect is over)
  @debris_ms 4_000

  @crawlers %{normal: 43_879, veteran: 69_179}
  @crawlers_each 2
  @crawlers_most 4
  @crawler_level %{normal: 28, veteran: 50}
  @ragebot_faction 233

  @doc "Where the debris may fall."
  def debris_places, do: @debris_places

  @impl true
  def on_load(_ctx), do: {[], %{watching: [], leaving: [], entered: false}}

  # -- his entrance -------------------------------------------------------------------------------------------------------------

  # He comes in with the teleporter, before the group is in his room.
  @impl true
  def on_add_to_map(%{type: :creature, creature_id: id, guid: axiom}, ctx) when id in @axiom do
    if Context.public_event_phase(ctx, @event) != nil and not Context.state(ctx).entered,
      do: [{:set_flags, axiom, @held}],
      else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_public_event_objective(@event, @control_room, :succeeded, _count, ctx) do
    players = for p <- Context.players(ctx), do: p.guid
    each = for axiom <- axioms(ctx), do: {:set_flags, axiom, %{@held | invulnerable: false, untargetable: false}}

    show =
      for player <- players do
        for(axiom <- axioms(ctx), do: {:hide_from, player, axiom}) ++
          [{:cinematic, player, RageLogicBossIntro}, {:timer, {:seen, player}, RageLogicBossIntro.duration_ms() + @grace_ms}]
      end

    {each ++ List.flatten(show), %{Context.state(ctx) | watching: players, entered: true}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_cinematic_end(player, RageLogicBossIntro, ctx), do: seen(player, ctx)
  def on_cinematic_end(player, RageLogicDeparture, ctx), do: gone(player, ctx)
  def on_cinematic_end(_player, _cinematic, _ctx), do: :ok

  defp seen(player, ctx) do
    s = Context.state(ctx)

    if player in s.watching do
      watching = List.delete(s.watching, player)
      back = if Context.player(ctx, player), do: for(axiom <- axioms(ctx), do: {:show_to, player, axiom}), else: []
      ready = if watching == [], do: for(axiom <- axioms(ctx), do: {:set_flags, axiom, %{passive: false}}), else: []
      {[{:cancel_timer, {:seen, player}}] ++ back ++ ready, %{s | watching: watching}}
    else
      :ok
    end
  end

  # -- Smash N' Trash -----------------------------------------------------------------------------------------------------------

  @impl true
  def on_signal("smash_n_trash", _data, _ctx), do: [{:timer, :debris, @blow_ms}]

  # An Escape Pod was used (`Scripts.RageLogicExit`).
  def on_signal(:depart, player, ctx) do
    s = Context.state(ctx)

    if player in s.leaving do
      :ok
    else
      {for(axiom <- axioms(ctx), do: {:hide_from, player, axiom}) ++
         [{:cinematic, player, RageLogicDeparture}, {:timer, {:gone, player}, RageLogicDeparture.duration_ms() + @grace_ms}],
       %{s | leaving: [player | s.leaving]}}
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:seen, player}, _data, ctx), do: seen(player, ctx)
  def on_timer({:gone, player}, _data, ctx), do: gone(player, ctx)

  def on_timer(:debris, _data, ctx) do
    case fighting(ctx) do
      nil ->
        :ok

      _axiom ->
        places = Enum.take_random(@debris_places, @heaps)

        [
          {:spawn, @debris_unit, places, %{tag: :debris, faction: @ragebot_faction, level: level(ctx)}},
          {:set_flags, {:spawned, :debris}, %{passive: true, stationary: true, untargetable: true}},
          {:cast, {:spawned, :debris}, @falling_debris, :self},
          {:timer, :crawlers, @fall_ms, Enum.take(places, @crawlers_each)},
          {:timer, :debris_gone, @debris_ms}
        ]
    end
  end

  def on_timer(:crawlers, places, ctx) do
    crawler = @crawlers[Shiphand.difficulty(ctx)]
    about = Enum.count(Context.creatures(ctx, crawler), & &1.alive?)
    places = Enum.take(places, max(@crawlers_most - about, 0))

    if fighting(ctx) && places != [],
      do: [
        {:spawn, crawler, places, %{tag: :crawler, faction: @ragebot_faction, level: level(ctx), aggro: true}},
        # (they keep coming while he lives: a boss's adds, which drop nothing)
        {:set_flags, {:spawned, :crawler}, %{no_loot: true}}
      ],
      else: :ok
  end

  def on_timer(:debris_gone, _data, _ctx), do: [{:despawn, {:spawned, :debris}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # He is back at his place: the next try begins without crawlers.
  @impl true
  def on_unit_evade(%{creature_id: id}, _ctx) when id in @axiom,
    do: [{:cancel_timer, :debris}, {:cancel_timer, :crawlers}, {:despawn, {:spawned, :debris}}, {:despawn, {:spawned, :crawler}}]

  def on_unit_evade(_unit, _ctx), do: :ok

  # -- the way home ------------------------------------------------------------------------------------------------------------

  defp gone(player, ctx) do
    s = Context.state(ctx)

    if player in s.leaving do
      leave = if Context.player(ctx, player), do: [{:leave_instance, player}], else: []
      {[{:cancel_timer, {:gone, player}}] ++ leave, %{s | leaving: List.delete(s.leaving, player)}}
    else
      :ok
    end
  end

  defp axioms(ctx), do: for(id <- @axiom, unit <- Context.creatures(ctx, id), do: unit.guid)

  defp fighting(ctx) do
    Enum.find(Enum.flat_map(@axiom, &Context.creatures(ctx, &1)), &(&1.alive? and &1.in_combat?))
  end

  defp level(ctx), do: @crawler_level[Shiphand.difficulty(ctx)]
end
