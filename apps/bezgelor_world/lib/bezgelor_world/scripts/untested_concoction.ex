defmodule BezgelorWorld.Scripts.UntestedConcoction do
  @moduledoc """
  The Untested Concoctions of Lazarin's Laboratory (Creature2 53779, Exo-Lab Z42) and of Mondo's Manufactory (54602,
  Exo-Lab Y23) in Blighthaven, and the two challenges they start: "Don't Drink the Juice" (1039 and 1051, "Fight off
  Hallucinated skeletons until the juice wears off").

  What retail did (a recording of 1051: https://www.youtube.com/watch?v=xZeLIMBL320&t=7521, and the client tables):

    * the cup asks "Drink Untested Concoction?" (ClientSideInteraction 1008); a yes starts the challenge, which runs
      one minute, and the drinker is in the lab's decrepit hall below, at its door (WorldLocation2 43031; 43032 is
      the same place in the other lab). The lab's own creatures are not there: the hall is full of Hallucinated
      Klaacktu (53766) and Braatooth (53767), about forty at any time, in the places of `places/0`;
    * each one killed counts two (0, 6, 8, 14 ... 66 of 20, 40 and 80: only even numbers in the whole run,
      `BezgelorWorld.Challenge`);
    * at gold the drinker is back beside the cup (45704; 45703 in the other lab).

  The skeletons are the drinker's alone, and the lab's creatures are out of their view until they are back
  (`{:hide_from, ...}`), so a player who fights in the hall itself and one who dreams there do not meet.

  Designed (docs/design/designed-values.md, "Don't Drink the Juice"): a fallen skeleton stands again after `rise_ms/0`,
  one in four is a Braatooth, a drinker who leaves the hall or dies has failed, and the cup does nothing for a
  player in combat. The grey light of the
  recording is not shown: which client effect it was is not known. Logs `[Concoction]`.
  """
  use BezgelorWorld.Script, creature: [53_779, 54_602]

  require Logger

  alias BezgelorWorld.Script.Context

  @dreams %{
    53_779 => %{challenge: 1039, arrive: 43_032, back: 45_703},
    54_602 => %{challenge: 1051, arrive: 43_031, back: 45_704}
  }

  @klaacktu 53_766
  @braatooth 53_767

  # Metres from the arrival marker, east (x) and south (z), so north is below zero: the red dots of the recording's minimap in the first
  # second, read at 1.55 m per pixel (the hall's width and its corridor in the client's markers), so about 3 m.
  @places [
    {-34, -15},
    {10, -15},
    {10, -17},
    {-12, -18},
    {-53, -18},
    {-15, -20},
    {53, -21},
    {-46, -21},
    {36, -24},
    {57, -26},
    {11, -27},
    {-47, -29},
    {-30, -30},
    {44, -30},
    {3, -33},
    {-37, -33},
    {28, -36},
    {25, -39},
    {-3, -42},
    {38, -42},
    {-58, -45},
    {-9, -46},
    {-37, -46},
    {-49, -47},
    {47, -47},
    {-28, -51},
    {-51, -52},
    {-18, -58},
    {15, -58},
    {34, -58},
    {22, -64},
    {-4, -64},
    {7, -73},
    {-9, -74},
    {3, -76}
  ]

  # The middle of the hall, north of the arrival marker (z), and how far from it the hall and its side rooms reach.
  @middle -52.0
  @reach 120.0
  @watch_ms 500

  @doc "The challenge, the arrival marker and the way back of the cup of Creature2 `creature_id`."
  def dream(creature_id), do: Map.fetch!(@dreams, creature_id)

  @doc "Where the skeletons stand, in metres from the arrival marker (`{x, z}`)."
  def places, do: @places

  @doc "The skeletons' Creature2 ids."
  def skeletons, do: [@klaacktu, @braatooth]

  @doc "How long after its fall a skeleton stands again (ms)."
  def rise_ms, do: 5_000

  @impl true
  def on_load(_ctx), do: {[], %{dreamers: %{}}}

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    %{challenge: challenge} = own_dream(ctx)

    cond do
      # (The drink takes the player out of the lab, and the lab's creatures out of their view.)
      Context.in_combat?(ctx, player) or Map.has_key?(Context.state(ctx).dreamers, player) ->
        :ok

      # Started from the challenge log: it runs without a drink, so this one leads to the skeletons.
      Context.challenge(ctx, player, challenge) != nil ->
        [{:timer, {:drunk, player}, 0}]

      true ->
        [{:challenge, player, :offer, challenge}, {:timer, {:drunk, player}, 0}]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:drunk, player}, _data, ctx) do
    s = Context.state(ctx)
    dream = own_dream(ctx)

    # The challenge has its own say (a cooldown, another of its type running): then the juice does nothing.
    if Map.has_key?(s.dreamers, player) or Context.challenge(ctx, player, dream.challenge) == nil do
      :ok
    else
      Logger.debug("[Concoction] #{player} drinks and dreams of #{inspect(hall(dream))}")
      hidden = lab_units(ctx, dream)

      {Enum.map(hidden, &{:hide_from, player, &1}) ++
         [{:teleport, player, {:world_location, dream.arrive}}] ++
         Enum.map(0..(length(@places) - 1), &rise(ctx, dream, player, &1)) ++
         [{:timer, :watch, @watch_ms}],
       put_in(s.dreamers[player], %{hidden: MapSet.new(hidden), inside: false})}
    end
  end

  def on_timer({:rise, player, place}, _data, ctx) do
    if Map.has_key?(Context.state(ctx).dreamers, player),
      do: [rise(ctx, own_dream(ctx), player, place)],
      else: :ok
  end

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    dream = own_dream(ctx)

    {actions, dreamers} =
      Enum.reduce(s.dreamers, {[], %{}}, fn {player, dreamer}, {actions, dreamers} ->
        case look(ctx, dream, player, dreamer) do
          {:dreams, more, dreamer} -> {actions ++ more, Map.put(dreamers, player, dreamer)}
          {:wakes, more} -> {actions ++ more, dreamers}
        end
      end)

    again = if dreamers == %{}, do: [], else: [{:timer, :watch, @watch_ms}]
    {actions ++ again, %{s | dreamers: dreamers}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_signal(:fell, %{player: player, place: place}, _ctx),
    do: [{:timer, {:rise, player, place}, rise_ms()}]

  def on_signal(_name, _data, _ctx), do: :ok

  defp look(ctx, dream, player, dreamer) do
    view = Context.player(ctx, player)
    runs? = Context.challenge(ctx, player, dream.challenge) != nil
    inside? = view != nil and in_hall?(dream, view.position)

    cond do
      view == nil ->
        {:wakes, [gone(player)]}

      not runs? and inside? and view.alive? ->
        {:wakes, [{:teleport, player, {:world_location, dream.back}} | wake(player, dreamer)]}

      not runs? ->
        {:wakes, wake(player, dreamer)}

      # (Not before they have been seen in the hall: the way there takes the client a moment.)
      not view.alive? or (dreamer.inside and not inside?) ->
        {:wakes, [{:challenge, player, :fail, dream.challenge} | wake(player, dreamer)]}

      true ->
        # A creature of the lab that came back to life meanwhile.
        new = Enum.reject(lab_units(ctx, dream), &MapSet.member?(dreamer.hidden, &1))

        {:dreams, Enum.map(new, &{:hide_from, player, &1}),
         %{
           hidden: MapSet.union(dreamer.hidden, MapSet.new(new)),
           inside: dreamer.inside or inside?
         }}
    end
  end

  defp wake(player, %{hidden: hidden}),
    do: [gone(player) | Enum.map(hidden, &{:show_to, player, &1})]

  defp gone(player), do: {:despawn, {:spawned, {:skeletons, player}}}

  defp rise(ctx, dream, player, place) do
    {x, y, z} = hall(dream)
    {dx, dz} = Enum.at(@places, place)
    creature = if rem(place, 4) == 3, do: @braatooth, else: @klaacktu

    {:spawn, creature, {x + dx, y, z + dz},
     tag: {:skeletons, player},
     only_for: player,
     keep_height: true,
     experience: false,
     yaw: :math.pi(),
     script_data: %{cup: ctx.owner, player: player, place: place}}
  end

  # The living units of the lab about the hall: what a dreamer does not see.
  defp lab_units(ctx, dream) do
    for c <- Context.creatures_in_range(ctx, middle(dream), @reach),
        c.creature_id not in [@klaacktu, @braatooth],
        do: c.guid
  end

  defp in_hall?(dream, position), do: Context.distance(position, middle(dream)) <= @reach

  defp middle(dream) do
    {x, y, z} = hall(dream)
    {x, y, z + @middle}
  end

  # The arrival marker's place, at the hall's door.
  defp hall(%{arrive: marker}) do
    {:ok, wl} = BezgelorData.get_world_location(marker)
    {wl.position0, wl.position1, wl.position2}
  end

  defp own_dream(ctx), do: dream(Context.owner(ctx).creature_id)
end

defmodule BezgelorWorld.Scripts.HallucinatedSkeleton do
  @moduledoc """
  A Hallucinated Klaacktu (53766) or Braatooth (53767) of an Untested Concoction's drinker: its fall is told to the cup,
  which has another stand in its place (`BezgelorWorld.Scripts.UntestedConcoction`). The kill itself counts for
  the challenge by the ordinary way.
  """
  use BezgelorWorld.Script, creature: [53_766, 53_767]

  alias BezgelorWorld.Script.Context

  @impl true
  def on_death(_killer, ctx) do
    case Context.spawn_data(ctx) do
      %{cup: cup, player: player, place: place} ->
        [{:signal, {:creature, cup}, :fell, %{player: player, place: place}}]

      _ ->
        :ok
    end
  end
end
