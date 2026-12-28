defmodule BezgelorWorld.Scripts.Housing.PumeraDen do
  @moduledoc """
  The Pumera Matriarch Den (HousingPlugItem 538, a 1x1 plot plug; GitHub #1020), a pumera to look after. A
  finished plug stands the journal "Observations in Pumera Care" (Creature2 71623,
  `BezgelorWorld.Housing.Plugs.prop_units/2`); this script brings the rest of the den: the matriarch (71372), her cubs
  (71376), Fresh Meat (71377), and a Pumera Ward (71607) or a Pumera Lure (71608).
  Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client tables** (reference):

    * Fresh Meat is picked up in 2 s (Spell4 81877 "Fresh Pumera Food", which the player then carries), and the matriarch
      is fed with it in 5 s (81893 "Feeding", which takes it off them). The client offers the meat to the residence's owner
      alone, and shows the ward and the lure to nobody else.
    * Six texts give the matriarch's health and her cubs, from average health and none to the best and five (700142 to
      700146 and 700415). The last is what the achievement Den Mother (6748, text 718314) asks for.
    * The ward asks whether the pumera shall leave the plot (text 700158) and the lure brings it back (82269 and 82270,
      yes or no).
    * The journal is a datacube the client opens itself.

  **Designed** (docs/design/designed-values.md, "Pumera Matriarch Den"): that each meal is worth one cub, that new meat
  lies there a minute after the last was taken, that a den which is well looked after stays so, where they all are, and
  that the residence keeps it for its plot, also while the plug is away. Logs `[Script] PumeraDen`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 538
  @journal 71_623
  @matriarch 71_372
  @cub 71_376
  @meat 71_377
  @ward 71_607
  @lure 71_608

  @carried 81_877
  @remove 82_269
  @summon 82_270
  @den_mother 6_748

  # The matriarch's health by how often she was fed: a LocalizedText id each.
  @health [700_142, 700_143, 700_144, 700_145, 700_415, 700_146]
  @most length(@health) - 1

  @meat_ms 60_000
  @look_ms 2_000
  # The cell's reach around its journal (m).
  @plot_reach 25.0

  # Where each is in the cell, and its yaw.
  @places %{
    :matriarch => {{-1.0, -0.5, -2.0}, -1.9},
    {:cub, 1} => {{1.5, -0.5, -3.5}, -2.3},
    {:cub, 2} => {{-3.5, -0.5, -3.0}, -1.2},
    {:cub, 3} => {{0.5, -0.4, 0.0}, -2.6},
    {:cub, 4} => {{-4.5, -0.5, -0.5}, -1.9},
    {:cub, 5} => {{2.5, -0.5, -1.0}, -1.7},
    :meat => {{7.4, 0.0, -0.6}, 0.0},
    :ward => {{6.5, 0.0, 5.0}, 0.0},
    :lure => {{6.5, 0.0, 5.0}, 0.0}
  }

  @doc "The den's Creature2 ids."
  def units,
    do: %{
      journal: @journal,
      matriarch: @matriarch,
      cub: @cub,
      meat: @meat,
      ward: @ward,
      lure: @lure
    }

  @doc "The Spell4 ids of the meat a player carries and of the ward's and the lure's questions."
  def spells, do: %{carried: @carried, remove: @remove, summon: @summon}

  @doc "The text of the matriarch's health after `meals` meals (0..5)."
  @spec health_text(0..5) :: pos_integer()
  def health_text(meals), do: Enum.at(@health, meals)

  @doc "How many meals bring the matriarch to superb health."
  def most, do: @most

  @doc "The achievement for that."
  def achievement, do: @den_mother

  @doc "How long after the last meat was taken new meat lies there (ms)."
  def meat_ms, do: @meat_ms

  @doc "Who is in a den after `meals` meals, its pumeras `away?` or not, and with or without meat (`meat?`)."
  @spec members(0..5, boolean(), boolean()) :: [atom() | {:cub, 1..5}]
  def members(_meals, true, _meat?), do: [:lure]

  def members(meals, false, meat?),
    do:
      [:matriarch, :ward] ++
        for(n <- 1..meals//1, do: {:cub, n}) ++ if(meat?, do: [:meat], else: [])

  @doc "Where each member of a den is in its cell: its place and its yaw."
  def places, do: @places

  # `meat`: journal => when new meat lies there (monotonic ms); `carrying`: the players with meat.
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, 0}], %{meat: %{}, carrying: MapSet.new(), dens: []}}

  @impl true
  def on_timer(:look, _data, ctx) do
    state = Context.state(ctx)
    journals = Context.creatures(ctx, @journal)
    dens = Enum.map(journals, & &1.guid)

    gone =
      for den <- state.dens -- dens,
          member <- Map.keys(@places),
          action <- PlugUnits.despawn(ctx, {den, member}),
          do: action

    {gone ++ Enum.flat_map(journals, &populate(ctx, state, &1)) ++ [{:timer, :look, @look_ms}],
     %{state | dens: dens, meat: Map.take(state.meat, dens)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp populate(ctx, state, %{guid: den} = journal) do
    {meals, away?} = care(ctx, journal)

    members =
      members(meals, away?, Context.now(ctx) >= Map.get(state.meat, den, Context.now(ctx)))

    Enum.flat_map(@places, fn {member, {offset, yaw}} ->
      here? = Enum.any?(Context.spawned(ctx, {den, member}), &Context.creature(ctx, &1))

      cond do
        member in members and not here? ->
          [
            {:spawn, creature(member), PlugUnits.place(journal, @plug, :pumera_journal, offset),
             tag: {den, member}, yaw: yaw, keep_height: true, socket_id: journal.socket_id},
            {:set_flags, {:spawned, {den, member}},
             %{passive: true, stationary: true, invulnerable: true}}
          ]

        member not in members and here? ->
          PlugUnits.despawn(ctx, {den, member})

        true ->
          []
      end
    end)
  end

  defp creature(:matriarch), do: @matriarch
  defp creature({:cub, _n}), do: @cub
  defp creature(:meat), do: @meat
  defp creature(:ward), do: @ward
  defp creature(:lure), do: @lure

  # -- how the den is looked after --------------------------------------------------------------------------

  # How often the matriarch of the journal's plot was fed, and whether the pumeras were sent away.
  defp care(ctx, journal) do
    case Context.kept(ctx, key(journal)) do
      [meals, away] when meals in 0..@most//1 -> {meals, away == 1}
      _ -> {0, false}
    end
  end

  defp keep(journal, meals, away?),
    do: {:residence_keeps, key(journal), [meals, if(away?, do: 1, else: 0)]}

  defp key(%{plot: plot}), do: "#{plot}:pumera"

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @meat} = unit, kind, ctx)
      when kind in [:activate, :plain] do
    state = Context.state(ctx)

    with true <- Context.residence_owner?(ctx, player),
         %{guid: den} <- journal(ctx, unit.position) do
      {[{:despawn, {:spawned, {den, :meat}}}],
       %{
         state
         | meat: Map.put(state.meat, den, Context.now(ctx) + @meat_ms),
           carrying: MapSet.put(state.carrying, player)
       }}
    else
      _ -> [{:remove_aura, player, @carried}]
    end
  end

  def on_activate(%{guid: player}, %{creature_id: @matriarch} = unit, kind, ctx)
      when kind in [:activate, :plain] do
    state = Context.state(ctx)

    with true <- player in state.carrying,
         %{} = journal <- journal(ctx, unit.position) do
      {meals, away?} = care(ctx, journal)
      meals = min(meals + 1, @most)

      {[
         {:log, :info,
          "#{player} fed the matriarch of plot #{journal.plot}: #{meals} of #{@most}"},
         {:remove_aura, player, @carried},
         keep(journal, meals, away?),
         {:packet, player, ServerStoryPanelCustomShow.new(:default, health_text(meals))},
         {:timer, :look, 0}
       ] ++ if(meals == @most, do: [{:award, player, @den_mother}], else: []),
       %{state | carrying: MapSet.delete(state.carrying, player)}}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The ward's and the lure's yes.
  @impl true
  def on_interaction_answer(player, spell4_id, :succeeded, ctx)
      when spell4_id in [@remove, @summon] do
    with true <- Context.residence_owner?(ctx, player),
         %{position: at} <- Context.player(ctx, player),
         %{} = journal <- journal(ctx, at) do
      {meals, _away?} = care(ctx, journal)
      [keep(journal, meals, spell4_id == @remove), {:timer, :look, 0}]
    else
      _ -> :ok
    end
  end

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Context.state(ctx)

    {PlugUnits.put_away(ctx, player, [@carried]),
     %{state | carrying: MapSet.delete(state.carrying, player)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  defp journal(ctx, at), do: PlugUnits.nearest(ctx, @journal, at, @plot_reach)
end
