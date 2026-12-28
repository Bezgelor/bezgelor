defmodule BezgelorWorld.Scripts.AvrasLairRooms do
  @moduledoc """
  What goes on in the two side rooms of Avra's Lair (Whitevale, WorldZone 1117) around whoever comes to see her, as a
  recording of the live game shows it (https://www.youtube.com/watch?v=hVUE_kVAb2I, 1:10 to 2:48 and 2:57 to 3:56; GitHub #3576).

    * **The interrogation** (south): the Black Hoods Researcher (22016) has a Dominion Captive (22044) under the shocker, and an
      Assistant (22017) walks up and down behind them, between the ends of her captured path. Four exchanges, one after the other.
    * **The weapons room** (north): a Weapons Specialist (21994) and a Junior Weapons Tech (21993) send a Jabbitron 800 (21992) off
      with a bomb. It runs the client's path for it (Spline2 6139), stops at the dummy where the path has its event, and ends
      at the Explosion Controller (22284), where it blows up.

  The captures have the people, the assistant's walk and the jabbit's path; the lines (LocalizedText, the ids below)
  are named by no table. Each room begins as a player comes near it and rests when nobody is near any more.

  Designed (docs/design/designed-values.md, Quests, "The rooms of Avra's Lair"): that the exchanges follow each other in the
  recording's order, how near a player has to come for a room to begin and how far to go for it to rest, how long it is still after a round, and the
  spells of the shock and the blast.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorData.Store
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.AvrasLair

  @researcher {:creature_id, 22_016}
  @captive {:creature_id, 22_044}
  @assistant {:creature_id, 22_017}
  @shocker {:creature_id, 35_568}
  @specialist {:creature_id, 21_994}
  @tech {:creature_id, 21_993}
  @jabbitron 21_992

  @scream 188_059
  # Chosen by their look, and cast for it alone: what their own rows do (damage, a knockback) is no part of the scene.
  @shock 46_717
  @blast 27_783
  # What throws the captive up as the shock begins.
  @jolt 54_038
  @laugh 29
  @cower 239

  # {ms, what}, from the first line of the round.
  @interrogation [
    {0, {:line, @captive, 188_149}},
    {5_000, {:line, @researcher, 188_150}},
    {10_000, :shock},
    {12_000, {:line, @researcher, 188_151}},
    {17_250, {:line, @assistant, 188_156}},
    {28_500, {:line, @researcher, 188_160}},
    {30_500, :flinch},
    {33_250, {:line, @researcher, 188_163}},
    {37_250, :rise},
    {41_750, {:line, @captive, 188_172}},
    {47_750, {:line, @researcher, 188_170}},
    {53_500, :shock},
    {55_500, {:line, @researcher, 188_171}},
    {59_650, {:line, @assistant, 188_174}},
    {64_500, {:line, @researcher, 188_177}},
    {80_500, {:line, @researcher, 188_113}},
    {82_750, :shock},
    {84_750, {:line, @researcher, 188_139}},
    {85_750, {:emote, @researcher, @laugh}},
    {88_500, {:line, @assistant, 188_154}},
    {94_750, {:line, @captive, 188_141}},
    {112_000, :again}
  ]

  @weapons [
    {0, {:line, @specialist, 187_891, 131}},
    {5_000, {:line, @tech, 187_892, 195}},
    {8_000, :deploy},
    {10_000, {:line, @specialist, 187_893, 131}},
    {15_500, {:line, @tech, 187_894, 8540}},
    {20_000, {:line, @specialist, 187_895, 153}},
    {21_000, {:run, :to_dummy}},
    {31_700, {:run, :to_controller}},
    {34_000, {:line, @tech, 187_897, 131}},
    {35_700, :blast},
    # (its own blast is not drawn once it is gone)
    {36_400, :gone},
    {38_500, {:line, @specialist, 187_898, 7490}},
    {44_000, {:line, @tech, 187_899, 131}},
    {46_000, {:line, @specialist, 187_900}},
    {70_000, :again}
  ]

  @rooms %{interrogation: @interrogation, weapons: @weapons}

  # How far a line's gesture is seen, as far as the line is heard.
  @seen 155.0

  # Where the rooms' people stand. A room goes on while a player is this near them: Avra's hall is 74 m and 76 m away, and
  # in the recording nothing of the rooms is heard there.
  @places %{interrogation: {4452.0, -1063.3, -1125.0}, weapons: {4450.6, -1063.3, -1241.0}}
  @kept_within 60.0

  # The ends of the assistant's path (Spline2 6142).
  @assistant_ends [{4446.4, -1063.4, -1119.1}, {4460.4, -1063.4, -1122.4}]
  @path 6139
  @path_speed 10.0

  @doc "A room's round: `{ms, what}` from its first line."
  @spec beats(:interrogation | :weapons) :: [{non_neg_integer(), term()}]
  def beats(room), do: Map.fetch!(@rooms, room)

  @doc "The spell (Spell4) of the shock."
  def shock, do: @shock

  @doc "The spell (Spell4) of the blast."
  def blast, do: @blast

  # The rooms that play.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  # A player has come up to a room (`Interrogation`, `Weapons`).
  @impl true
  def on_signal(:near_room, room, ctx) when is_map_key(@rooms, room) do
    if MapSet.member?(state(ctx), room),
      do: :ok,
      else: {begin(room) ++ [{:timer, {room, 0}, 0}], MapSet.put(state(ctx), room)}
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({room, index}, _data, ctx) when is_map_key(@rooms, room) do
    if Context.players_in_range(ctx, @places[room], @kept_within) == [] do
      {quiet(room), MapSet.delete(state(ctx), room)}
    else
      {ms, what} = Enum.at(@rooms[room], index)
      play(what) ++ next(room, index, ms)
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp next(room, index, ms) do
    case Enum.at(@rooms[room], index + 1) do
      nil -> [{:timer, {room, 0}, 0}]
      {later, _what} -> [{:timer, {room, index + 1}, later - ms}]
    end
  end

  # (Her captured path runs once and leaves her at its end.)
  defp begin(:interrogation),
    do: [
      {:patrol, @assistant, @assistant_ends, speed: 3.0, mode: :back_and_forth, pause_ms: 5_000}
    ]

  defp begin(:weapons), do: []

  defp play({:line, who, text}), do: [{:say, who, AvrasLair.line(text)}]

  defp play({:line, who, text, gesture}),
    do: [{:say, who, AvrasLair.line(text)}, {:visual_effect, who, gesture, @seen}]

  defp play({:emote, who, emote}), do: [{:emote, who, emote, :silent}]

  defp play(:shock),
    do: [
      {:cast, @captive, @shock, @captive, visual_only: true, visual_target: true},
      {:cast, @shocker, @jolt, @captive, visual_only: true, visual_target: true},
      {:say, @captive, AvrasLair.line(@scream)}
    ]

  defp play(:flinch),
    do: [{:emote, @captive, @cower, :silent}, {:say, @captive, AvrasLair.line(188_161)}]

  defp play(:rise), do: [{:stand_state, @captive, 0}]

  # The captured jabbit has run its path once and stands at its end: each round has one of its own.
  defp play(:deploy) do
    [{x, y, z} | _] = path()

    [
      {:despawn, {:creature_id, @jabbitron}},
      {:spawn, @jabbitron, {x, y, z}, %{tag: :jabbit, keep_height: true}},
      {:set_flags, {:spawned, :jabbit}, %{invulnerable: true, passive: true, stationary: true}}
    ]
  end

  defp play({:run, :to_dummy}),
    do: [{:pose, {:spawned, :jabbit}, samples(Enum.take(path(), stop() + 1))}]

  defp play({:run, :to_controller}),
    do: [{:pose, {:spawned, :jabbit}, samples(Enum.drop(path(), stop()))}]

  defp play(:blast),
    do: [{:cast, {:spawned, :jabbit}, @blast, :self, visual_only: true}]

  defp play(:gone), do: [{:despawn, {:spawned, :jabbit}}]

  defp play(:again), do: []

  defp quiet(:weapons), do: [{:despawn, {:spawned, :jabbit}}]
  defp quiet(:interrogation), do: [{:stand_state, @captive, 0}]

  # The nodes of the client's path, each place once.
  defp path do
    for(
      %{position0: x, position1: y, position2: z} <- Store.get_spline_nodes(@path),
      do: {x, y, z}
    )
    |> Enum.dedup()
  end

  # Where the path has its event: the jabbit stops there.
  defp stop do
    %{position0: x, position1: y, position2: z} =
      Enum.find(Store.get_spline_nodes(@path), &((Map.get(&1, :event_id) || 0) != 0))

    Enum.find_index(path(), &(&1 == {x, y, z}))
  end

  # One motion through the points at the path's speed, looking ahead.
  defp samples([first | rest] = points) do
    {samples, _} =
      points
      |> Enum.zip(rest ++ [nil])
      |> Enum.map_reduce({0.0, first}, fn {at, ahead}, {ms, before} ->
        ms = ms + distance(before, at) / @path_speed * 1_000
        {{round(ms), at, ahead || beyond(before, at)}, {ms, at}}
      end)

    samples
  end

  defp beyond({ax, _, az}, {bx, by, bz}), do: {2 * bx - ax, by, 2 * bz - az}
  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end

defmodule BezgelorWorld.Scripts.AvrasLairRooms.Interrogation do
  @moduledoc "The Researcher of the interrogation: it begins as a player comes up to the journal 28 m from him (`AvrasLairRooms`)."
  use BezgelorWorld.Script, creature: 22_016, range: 28.0

  @impl true
  def on_enter_range(_player, _ctx), do: [{:signal, :map, :near_room, :interrogation}]
end

defmodule BezgelorWorld.Scripts.AvrasLairRooms.Weapons do
  @moduledoc "The Weapons Specialist: the test begins as a player walks in past the room's two guards (`AvrasLairRooms`)."
  use BezgelorWorld.Script, creature: 21_994, range: 10.0

  @impl true
  def on_enter_range(_player, _ctx), do: [{:signal, :map, :near_room, :weapons}]
end
