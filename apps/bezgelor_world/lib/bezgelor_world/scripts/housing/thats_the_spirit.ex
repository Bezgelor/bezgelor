defmodule BezgelorWorld.Scripts.Housing.ThatsTheSpirit do
  @moduledoc """
  That's the Spirit! (challenge 636), the challenge of the Bone Pit (plug 128): "Drag the Spirits
  of the Darned to active Spirit-Trappers before time runs out", 20 in 3:00. Its Spirit Zapper and
  Spirit Trappers stand on the plot by `BezgelorWorld.Housing.PlugChallenges` and
  `Zone.HousingPlugs`; this module is the Spirit Zapper's script (Creature2 37881), which keeps the
  pit's spirits and the drags.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md; a recording, and the client
  tables):

    * using the Spirit Zapper by the pit ("Use Spirit Zapper"; the unit has no activate spell)
      starts the challenge, and a red-bordered banner in the upper middle of the screen says "Use
      the Spirit Zapper to drag Spirits into active Spirit Trappers... for Science!" (text 438730,
      which no client table names) for a few seconds;
    * the player targets a Spirit of the Darned (37810, a faint ghost) in the pit and channels the
      Spirit Zapper (Spell4 40716: a 6 s channel, 17 m, 6 s recharge, its cast group the spirits;
      "Spirit Zapper locked on! Pull the Spirit into a Spirit Trapper!") while walking to a glowing
      Spirit Trapper (37868, 37873, 37874, dish-shaped pedestals around the pit); the spirit comes
      along, the trapper takes it, counts one and goes dark for a while ("You cannot do that yet"
      at a dark one); the player carries a gun the whole time (Spell4 46317 "Spirit Zapper
      Equipped", a DisguiseOutfit);
    * the challenge's ability is the Spirit Zapper (its target, 40716), and the client names a
      spell "C636 Advance Challenge" (40883).

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * a use of the zapper by a player who does not run the challenge starts it; the player is given
      "Spirit Zapper Equipped" until the run ends, and the banner (an Urgent story panel, 5 s);
    * `spirit_count/0` spirits drift about the pit (`pit/0`), each to another of its spots every
      few seconds; a spirit dragged in, or taken, is replaced by a new one after `respawn_ms/0`;
    * the challenge's ability button is not shown (the shortcut that names it was withdrawn), so a
      running player who selects a free spirit of the pit within `zap_range/0` m casts the Spirit
      Zapper at it (`{:player_cast, ...}`) and drags it for `channel_ms/0`: it follows `follow_m/0`
      m behind the player; once it is within `trap_range/0` m of a trapper that is not dark it is
      taken, counts one, and the trapper is dark for `dark_ms/0`: its model goes from its second
      state back to its first (`PlugChallenges.trapper_lit/0`, `trapper_dark/0`) and returns when it
      is lit again; a drag that ends without a trapper lets the spirit go back into the pit;
    * the zapper looks at the drags every `watch_ms/0`; the channel's casts count nothing by
      themselves (`BezgelorWorld.Challenge`).

  Logs `[Spirit]`.
  """
  use BezgelorWorld.Script, creature: [37_881], name: "SpiritZapper"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 636
  @spirit 37_810
  @trappers [37_868, 37_873, 37_874]
  @zap 40_716
  @equipped 46_317
  @banner 438_730

  # Spots on the floor of the pit (world 1701), offsets from the cell's centre and ground: the
  # terrain's height at each. Derived from the cell's terrain.
  @pit [
    {0.0, -4.2, 0.5},
    {-3.0, -3.6, -2.0},
    {3.0, -3.3, -2.0},
    {-1.5, -2.9, 5.0},
    {2.5, -3.3, 4.0},
    {0.0, -3.6, -4.0},
    {-4.0, -3.1, 1.0},
    {4.0, -3.4, 0.0}
  ]

  @doc "Challenge 636."
  def challenge, do: @challenge

  @doc "The Spirit of the Darned's Creature2 id (37810)."
  def spirit, do: @spirit

  @doc "The Spirit Trappers' Creature2 ids."
  def trappers, do: @trappers

  @doc "Spell4 40716, Spirit Zapper: the channel that drags a spirit."
  def zap, do: @zap

  @doc "Spell4 46317, Spirit Zapper Equipped: the gun a running player carries."
  def equipped, do: @equipped

  @doc "The banner's text (438730)."
  def banner, do: @banner

  @doc "Spots on the pit's floor: offsets {dx, dy, dz} from the Bone Pit cell's centre and ground."
  def pit, do: @pit

  @doc "How many spirits are in the pit at once (a guess: the recording does not show it)."
  def spirit_count, do: 5

  @doc "How far a spirit can be from the player who zaps it (m): Spirit Zapper's range."
  def zap_range, do: 17.0

  @doc "How long a drag lasts (ms): the Spirit Zapper's channel."
  def channel_ms, do: 6_000

  @doc "How far behind the player a dragged spirit follows (m)."
  def follow_m, do: 2.0

  @doc "How fast a dragged spirit follows (m/s), faster than a player runs."
  def drag_speed, do: 10.0

  @doc "How close to a trapper a dragged spirit is taken (m)."
  def trap_range, do: 3.5

  @doc "How long a trapper that took a spirit stays dark (ms)."
  def dark_ms, do: 15_000

  @doc "How long after a spirit is taken a new one appears in the pit (ms)."
  def respawn_ms, do: 5_000

  @doc "How fast a spirit drifts about the pit (m/s)."
  def drift_speed, do: 1.5

  @doc "How often the zapper looks at the drags (ms)."
  def watch_ms, do: 250

  @doc "The pit's spots on a plot whose area is `area`."
  @spec pit_places(map()) :: [{float(), float(), float()}]
  def pit_places(area), do: for(offset <- @pit, do: PlugChallenges.place(offset, area))

  @doc """
  Where a dragged spirit at `spirit` goes, `follow_m/0` m from the player at `player` on its side,
  or nil when it is that close already.
  """
  @spec follow_point({number(), number(), number()}, {number(), number(), number()}) ::
          {float(), float(), float()} | nil
  def follow_point({px, py, pz}, {sx, _sy, sz}) do
    d = :math.sqrt((sx - px) ** 2 + (sz - pz) ** 2)

    if d <= follow_m() + 0.5 do
      nil
    else
      k = follow_m() / d
      {px + (sx - px) * k, py / 1, pz + (sz - pz) * k}
    end
  end

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:timer, :populate, 0},
       {:timer, :watch, watch_ms()}
     ], %{drags: %{}, dark: %{}, runners: MapSet.new(), drift: %{}}}
  end

  @impl true
  def on_unload(ctx) do
    s = Context.state(ctx)

    [{:despawn, {:spawned, :spirit}} | for(p <- s.runners, do: {:remove_aura, p, @equipped})] ++
      for {t, _until} <- s.dark, do: {:stand_state, t, PlugChallenges.trapper_lit()}
  end

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    if Context.challenge(ctx, player, @challenge) == nil do
      Logger.debug("[Spirit] #{player} took the Spirit Zapper on plot #{inspect(plot(ctx))}")
      [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without this unit (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: @challenge}, _ctx),
    do: [{:timer, {:started, player}, 0}]

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:populate, _data, ctx) do
    case area(ctx) do
      %{} = area ->
        places = area |> pit_places() |> Enum.take(spirit_count())
        Enum.flat_map(places, &spawn_spirit(ctx, &1))

      _ ->
        :ok
    end
  end

  def on_timer({:respawn, _taken}, _data, ctx) do
    case area(ctx) do
      %{} = area -> spawn_spirit(ctx, Enum.random(pit_places(area)))
      _ -> :ok
    end
  end

  def on_timer({:started, player}, _data, ctx) do
    s = Context.state(ctx)

    if Context.challenge(ctx, player, @challenge) != nil do
      {[
         {:apply_aura, player, @equipped},
         {:packet, player, ServerStoryPanelCustomShow.new(:urgent, @banner)}
       ], %{s | runners: MapSet.put(s.runners, player)}}
    else
      :ok
    end
  end

  def on_timer(:watch, _data, ctx) do
    {actions, s} = watch(ctx, Context.state(ctx), Context.now(ctx))
    {actions ++ [{:timer, :watch, watch_ms()}], s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp spawn_spirit(ctx, position) do
    data = Map.merge(Context.spawn_data(ctx) || %{}, %{zapper: ctx.owner})

    [
      {:spawn, @spirit, position, keep_height: true, tag: :spirit, script_data: data},
      {:set_flags, {:spawned, :spirit}, %{passive: true, invulnerable: true}},
      {:auto_attack, {:spawned, :spirit}, false}
    ]
  end

  # One look: the runs that ended, the drags (follow, taken, ended), the new drags, the drifting.
  defp watch(ctx, s, now) do
    area = area(ctx)
    players = Map.new(Context.players(ctx), &{&1.guid, &1})
    running? = fn guid -> Context.challenge(ctx, guid, @challenge) != nil end

    spirits =
      for guid <- Context.spawned(ctx, :spirit),
          %{} = c <- [Context.creature(ctx, guid)],
          c.alive?,
          into: %{},
          do: {guid, c}

    dark = for {t, until} <- s.dark, until > now, into: %{}, do: {t, until}

    lit =
      for {t, until} <- s.dark, until <= now, do: {:stand_state, t, PlugChallenges.trapper_lit()}

    ended = for p <- s.runners, not running?.(p), do: p
    off = lit ++ for p <- ended, do: {:remove_aura, p, @equipped}
    s = %{s | runners: MapSet.difference(s.runners, MapSet.new(ended)), dark: dark}

    {drag_actions, s, taken} = drags(ctx, s, now, players, spirits, area, running?)
    # (a spirit taken now is gone: no one zaps it, still selected, as it goes)
    spirits = Map.drop(spirits, taken)
    {zap_actions, s} = new_drags(s, now, players, spirits, area, running?)
    {drift_actions, s} = drift(s, now, spirits, area)

    {off ++ drag_actions ++ zap_actions ++ drift_actions, s}
  end

  defp drags(ctx, s, now, players, spirits, area, running?) do
    trappers =
      for id <- @trappers,
          t <- Context.creatures(ctx, id),
          PlugChallenges.inside?(area, t.position),
          do: t

    Enum.reduce(s.drags, {[], %{s | drags: %{}}, []}, fn {player, drag}, {actions, s, taken} ->
      spirit = Map.get(spirits, drag.spirit)
      p = Map.get(players, player)

      cond do
        spirit == nil ->
          {actions, s, taken}

        p == nil or not p.alive? or not running?.(player) or now >= drag.until ->
          {actions ++ release(drag.spirit, area), s, taken}

        trapper = active_trapper(trappers, s.dark, spirit.position) ->
          Logger.debug("[Spirit] #{player} trapped spirit #{drag.spirit} in #{trapper.guid}")

          {actions ++
             [
               {:challenge, player, {:advance, 1}, @challenge},
               {:despawn, drag.spirit},
               {:timer, {:respawn, drag.spirit}, respawn_ms()},
               {:stand_state, trapper.guid, PlugChallenges.trapper_dark()}
             ], %{s | dark: Map.put(s.dark, trapper.guid, now + dark_ms())},
           [drag.spirit | taken]}

        true ->
          follow =
            case follow_point(p.position, spirit.position) do
              nil -> []
              point -> [{:move_to, drag.spirit, point, drag_speed()}]
            end

          {actions ++ follow, %{s | drags: Map.put(s.drags, player, drag)}, taken}
      end
    end)
  end

  defp active_trapper(trappers, dark, position) do
    Enum.find(trappers, fn t ->
      not Map.has_key?(dark, t.guid) and Context.distance(t.position, position) <= trap_range()
    end)
  end

  # A running player on the plot who selected a free spirit within range, and drags none: the
  # Spirit Zapper is cast at it.
  defp new_drags(s, now, players, spirits, area, running?) do
    dragged = MapSet.new(s.drags, fn {_p, drag} -> drag.spirit end)

    Enum.reduce(players, {[], s}, fn {player, p}, {actions, s} ->
      target = Map.get(p, :target)
      spirit = Map.get(spirits, target)

      if p.alive? and not Map.has_key?(s.drags, player) and spirit != nil and
           not MapSet.member?(dragged, target) and PlugChallenges.inside?(area, p.position) and
           Context.distance(p.position, spirit.position) <= zap_range() and running?.(player) do
        Logger.debug("[Spirit] #{player} zapped spirit #{target}")

        {actions ++ [{:player_cast, player, @zap, target}, {:stop, target}],
         %{s | drags: Map.put(s.drags, player, %{spirit: target, until: now + channel_ms()})}}
      else
        {actions, s}
      end
    end)
  end

  # The spirits no one drags drift to another spot of the pit every few seconds.
  defp drift(s, _now, _spirits, nil), do: {[], s}

  defp drift(s, now, spirits, area) do
    dragged = MapSet.new(s.drags, fn {_p, drag} -> drag.spirit end)

    {actions, drift} =
      Enum.reduce(spirits, {[], %{}}, fn {guid, _c}, {actions, drift} ->
        at = Map.get(s.drift, guid) || now + Enum.random(1_000..4_000)

        cond do
          MapSet.member?(dragged, guid) ->
            {actions, Map.put(drift, guid, now + 4_000)}

          now >= at ->
            to = Enum.random(pit_places(area))

            {[{:move_to, guid, to, drift_speed()} | actions],
             Map.put(drift, guid, now + Enum.random(4_000..8_000))}

          true ->
            {actions, Map.put(drift, guid, at)}
        end
      end)

    {Enum.reverse(actions), %{s | drift: drift}}
  end

  # A drag ended without a trapper: the spirit goes back into the pit.
  defp release(_spirit, nil), do: []

  defp release(spirit, area),
    do: [{:move_to, spirit, Enum.random(pit_places(area)), drag_speed() / 2}]

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end
