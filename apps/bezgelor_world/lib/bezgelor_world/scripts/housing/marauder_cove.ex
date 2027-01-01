defmodule BezgelorWorld.Scripts.Housing.MarauderCove do
  @moduledoc """
  The Marauder Cove (HousingPlugItem 536, a 1x2 plot plug; GitHub #1020), a place for a pirates' party (text 691377). A
  finished plug stands the journal "Fringebooter Freelancing" (Creature2 71624), the drinks and the three turrets on the
  cell's table, counter and guns (`BezgelorWorld.Housing.Plugs.prop_units/2`); this script brings the crew, the
  Fringebooters, and the notice that sends them away or calls them back.
  Research: `docs/research/2026-12-25-housing-party-plugs.md`.

  **From the client tables** (reference):

    * The crew: Captain, Chef, Corsair, Scoundrel, Smuggler and Razortail. The client says the lines of the first four
      itself when a player is near (their GossipSets).
    * The Eviction Notice (71491) asks "Evict" and the Recruitment Notice (71492) "Rally" (Spell4 82154 and 82155, yes or
      no), and the client shows both to the residence's owner alone.
    * The Tonic brings flitterflies for 30 s and the Vial makes its drinker sick, with a stun of 2 s; both spells take
      the bottle away. The Fire Ale burns, and a turret fires, by the client's own visuals.
    * The journal is a datacube the client opens itself.

  **Designed** (docs/design/designed-values.md, "Marauder Cove"): where each of them is, one of each kind, that the two
  notices are at one place, one at a time, that they mean the crew, and that the residence keeps the choice for its plot,
  also while the plug is away. Logs `[Script] MarauderCove`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 536
  @journal 71_624
  @evict 82_154
  @rally 82_155

  @look_ms 2_000

  # Who is in the cove: Creature2 id, the place in the cell, the yaw.
  @crew %{
    # Before the counter's sign, looking over the camp.
    captain: {71_535, {-2.6, -0.4, 6.5}, 0.0},
    # Behind the counter.
    chef: {71_536, {-3.0, 1.75, 19.0}, 0.0},
    # At the barbecue, at the table and at the coins.
    corsair: {71_488, {10.9, 0.2, -20.3}, 0.72},
    scoundrel: {71_489, {2.2, -0.3, -23.2}, 1.21},
    smuggler: {71_490, {-6.4, -0.3, -14.8}, 1.06},
    razortail: {71_493, {-6.3, -0.4, 4.0}, 0.0}
  }

  # On the counter's end by the ramp.
  @notices %{
    eviction: {71_491, {-6.6, 3.1, 14.0}, 0.0},
    recruitment: {71_492, {-6.6, 3.1, 14.0}, 0.0}
  }

  @places Map.merge(@crew, @notices)

  @doc "The crew and the two notices: `%{member => {Creature2 id, place in the cell, yaw}}`."
  def places, do: @places

  @doc "Who is in the cove while the crew is there, or away."
  @spec members(boolean()) :: [atom()]
  def members(true = _away?), do: [:recruitment]
  def members(false), do: [:eviction | Map.keys(@crew)]

  @doc "The Spell4 ids of the two notices' questions."
  def spells, do: %{evict: @evict, rally: @rally}

  @impl true
  def on_load(_ctx), do: {[{:timer, :look, 0}], %{coves: []}}

  @impl true
  def on_timer(:look, _data, ctx) do
    journals = Context.creatures(ctx, @journal)
    coves = Enum.map(journals, & &1.guid)

    gone =
      for cove <- Context.state(ctx).coves -- coves,
          member <- Map.keys(@places),
          action <- PlugUnits.despawn(ctx, {cove, member}),
          do: action

    {gone ++ Enum.flat_map(journals, &populate(ctx, &1)) ++ [{:timer, :look, @look_ms}],
     %{coves: coves}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp populate(ctx, %{guid: cove} = journal) do
    members = members(away?(ctx, journal))

    Enum.flat_map(@places, fn {member, {creature_id, offset, yaw}} ->
      here? = Context.spawned(ctx, {cove, member}) != []

      cond do
        member in members and not here? ->
          [
            {:spawn, creature_id, PlugUnits.place(journal, @plug, :cove_journal, offset),
             tag: {cove, member}, yaw: yaw, keep_height: true, socket_id: journal.socket_id},
            {:set_flags, {:spawned, {cove, member}},
             %{passive: true, stationary: true, invulnerable: true}}
          ]

        member not in members and here? ->
          PlugUnits.despawn(ctx, {cove, member})

        true ->
          []
      end
    end)
  end

  defp away?(ctx, journal), do: Context.kept(ctx, key(journal)) == [1]
  defp key(%{plot: plot}), do: "#{plot}:cove"

  # A notice's yes.
  @impl true
  def on_interaction_answer(player, spell4_id, :succeeded, ctx)
      when spell4_id in [@evict, @rally] do
    with true <- Context.residence_owner?(ctx, player),
         %{position: at} <- Context.player(ctx, player),
         away? = spell4_id == @evict,
         %{} = journal <- asked_at(ctx, at, if(away?, do: :eviction, else: :recruitment)) do
      [
        {:log, :info,
         "#{player} #{if away?, do: "sent away", else: "called back"} the crew of plot #{journal.plot}"},
        {:residence_keeps, key(journal), if(away?, do: [1])},
        {:timer, :look, 0}
      ]
    else
      _ -> :ok
    end
  end

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  # The journal of the cove whose notice is the one at `at`: a residence can have two, whose plots are neighbours, and
  # a cove's counter is as near to the other's journal as to its own.
  defp asked_at(ctx, at, notice) do
    for(
      journal <- Context.creatures(ctx, @journal),
      guid <- Context.spawned(ctx, {journal.guid, notice}),
      %{position: there} <- [Context.creature(ctx, guid)],
      do: {Context.distance(there, at), journal}
    )
    |> Enum.min_by(&elem(&1, 0), fn -> {nil, nil} end)
    |> elem(1)
  end
end
