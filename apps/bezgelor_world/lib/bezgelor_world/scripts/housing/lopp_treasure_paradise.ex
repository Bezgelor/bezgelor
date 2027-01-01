defmodule BezgelorWorld.Scripts.Housing.LoppTreasureParadise do
  @moduledoc """
  The Lopp Treasure Paradise (HousingPlugItem 535, a 1x2 plot plug; GitHub #1020), a camp of Lopps on their gold (text
  691358). A finished plug stands the Wheelbarrow (Creature2 71410) and the Shiny Leaf Hookah (71425) on those the cell
  draws (`BezgelorWorld.Housing.Plugs.prop_units/2`); this script brings the Shiny Seekers and their Treasure Cargo Kurg,
  and the Lopp Plushie that calls them back (`BezgelorWorld.Scripts.Housing.PlugCrew`).
  Research: `docs/research/2026-12-25-housing-lopp-snow.md`.

  **From the client tables** (reference):

    * The Lopps and the kurg: Shiny Seekers 71392 and 71393 and the Treasure Cargo Kurg 71432, and each of them again
      with the look of gold (71426, 71427 and 71433). The Lopps say their lines by themselves (their GossipSets).
    * The Wheelbarrow asks "Evacuate" (Spell4 81947) of the residence's owner alone, the Plushie "Summon" (81948) of
      the owner, a roommate or a neighbour, yes or no.
    * The Hookah casts "Shiny Seeker's Dream" (81979) on its user: the look of gold, and a change of their phase without
      an end.
    * Party Crasher (6212) is for a use of the Wheelbarrow, Shiny Vision (6213), for visions of gold (text 695260), for
      one of the Hookah (`BezgelorData.AchievementTypes`, type 16).

  **From the client's own picture of the plug** (reference, to a metre): nine Lopps and the kurg, and where they are.

  **Designed** (docs/design/designed-values.md, "Lopp Treasure Paradise"): that a dreamer sees the golden ones where
  everybody else sees the plain ones (how the dream's change of phase is read), that a second use of the Hookah ends it,
  who dances and who lies on the gold, which of the two Lopps is where, where the Plushie is, and that the residence keeps
  the answer for its plot. Logs `[Script] LoppTreasureParadise`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.{PlugCrew, PlugUnits}

  @wheelbarrow 71_410
  @plushie 71_411
  @hookah 71_425

  @evacuate 81_947
  @summon 81_948

  @look_ms 2_000
  # The dream (the Hookah's activate spell); its buffs last until they are taken off.
  @dream 81_979

  # StandState and Emotes row of a pose that is held; the Lopp's model has both.
  @dance {7, 91}
  @lie {7, 158}

  # Each Creature2 and the same in gold.
  @golden %{71_392 => 71_426, 71_393 => 71_427, 71_432 => 71_433}

  # Who is there: Creature2 id, the place in the cell, the yaw and the pose.
  @seekers %{
    # Behind the couch.
    kurg: {71_432, {-7.0, 0.4, 0.1}, -0.26, nil},
    # On the sand before it.
    sand_1: {71_392, {2.7, -0.5, -1.5}, -1.82, @dance},
    sand_2: {71_393, {5.3, -0.4, -2.7}, 2.8, nil},
    sand_3: {71_392, {6.0, -0.3, 1.2}, 0.53, @dance},
    # By the pole of the canopy, by the chest on the platform and by the gold.
    guard: {71_393, {9.9, -0.45, -21.2}, 2.7, nil},
    chest_1: {71_392, {4.0, 1.6, -21.5}, 0.84, nil},
    chest_2: {71_393, {4.2, 1.6, -23.5}, 2.31, nil},
    gold: {71_392, {0.2, 1.8, -21.6}, 3.13, nil},
    # On the gold, on their backs.
    lying_1: {71_393, {-2.0, 2.1, -17.5}, 1.57, @lie},
    lying_2: {71_392, {7.2, 0.1, -17.6}, 0.0, @lie}
  }

  @places Map.new(@seekers, fn {who, member} -> {{:plain, who}, member} end)
          |> Map.merge(
            Map.new(@seekers, fn {who, {creature_id, at, yaw, pose}} ->
              {{:golden, who}, {Map.fetch!(@golden, creature_id), at, yaw, pose}}
            end)
          )
          # On the grass beside the Wheelbarrow.
          |> Map.put(:plushie, {@plushie, {7.2, 0.45, 22.6}, 0.0, nil})

  @crew %{
    plug: 535,
    anchor: @wheelbarrow,
    kind: :paradise_wheelbarrow,
    key: "paradise",
    places: @places
  }

  @doc "The Lopps, the kurg and the Plushie (`PlugCrew.t/0`)."
  def crew, do: @crew

  @doc "Who is there, the Lopps sent `away?` or not, and with somebody who dreams or not."
  @spec members(boolean(), boolean()) :: [term()]
  def members(true = _away?, _dream?), do: [:plushie]

  def members(false, dream?) do
    looks = if dream?, do: [:plain, :golden], else: [:plain]
    for look <- looks, who <- Map.keys(@seekers), do: {look, who}
  end

  @doc "The Spell4 ids of the Wheelbarrow's and the Plushie's questions."
  def spells, do: %{evacuate: @evacuate, summon: @summon}

  # `camps`: the plugs' anchors; `dreams`: player => the plot whose Hookah gave them the dream.
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, 0}], %{camps: [], dreams: %{}}}

  @impl true
  def on_timer(:look, _data, ctx) do
    %{camps: before, dreams: dreams} = Context.state(ctx)
    camps = PlugCrew.anchors(ctx, @crew)
    plots = Enum.map(camps, & &1.plot)
    dreams = Map.filter(dreams, fn {_player, plot} -> plot in plots end)
    members = &members(PlugCrew.away?(ctx, @crew, &1), &1.plot in Map.values(dreams))

    {PlugCrew.look(ctx, @crew, before, members) ++
       Enum.flat_map(camps, &veils(ctx, &1, members.(&1), dreams)) ++ awake(ctx, dreams) ++
       [{:timer, :look, @look_ms}], %{camps: Enum.map(camps, & &1.guid), dreams: dreams}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Whoever no longer dreams keeps nothing of the dream on them.
  defp awake(ctx, dreams),
    do:
      for(
        %{guid: player} <- Context.players(ctx),
        not is_map_key(dreams, player),
        action <- PlugUnits.put_away(ctx, player, [@dream]),
        do: action
      )

  # The golden ones are for those who dream there, the plain ones for the others.
  defp veils(ctx, %{guid: camp, plot: plot}, members, dreams) do
    for %{guid: player} <- Context.players(ctx),
        unseen = if(dreams[player] == plot, do: :plain, else: :golden),
        {look, _who} = member when look in [:plain, :golden] <- members,
        action <- veil(ctx, player, {camp, member}, look == unseen),
        do: action
  end

  defp veil(ctx, player, tag, hide?) do
    case {hide?, Enum.any?(Context.spawned(ctx, tag), &Context.hidden_from?(ctx, player, &1))} do
      {true, false} -> [{:hide_from, player, {:spawned, tag}}]
      {false, true} -> [{:show_to, player, {:spawned, tag}}]
      _ -> []
    end
  end

  @impl true
  def on_interaction_answer(player, @evacuate, :succeeded, ctx),
    do: PlugCrew.answered(ctx, @crew, player, true, [:owner]) ++ [{:timer, :look, 0}]

  def on_interaction_answer(player, @summon, :succeeded, ctx),
    do:
      PlugCrew.answered(ctx, @crew, player, false, [:owner, :roommate, :neighbour]) ++
        [{:timer, :look, 0}]

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @hookah, guid: hookah}, kind, ctx)
      when kind in [:activate, :plain] do
    %{dreams: dreams} = state = Context.state(ctx)
    %{plot: plot} = Context.creature(ctx, hookah)

    dreams =
      if dreams[player] == plot,
        do: Map.delete(dreams, player),
        else: Map.put(dreams, player, plot)

    {[
       {:log, :info, "#{player} dreams of gold: #{is_map_key(dreams, player)}"},
       {:timer, :look, 0}
     ], %{state | dreams: dreams}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The dream ends when its player leaves the residence.
  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Context.state(ctx)
    {[], %{state | dreams: Map.delete(state.dreams, player)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok
end
