defmodule BezgelorWorld.Scripts.BarHooligans do
  @moduledoc """
  The Knockout Punch (Spell4 29093) at a Bar Hooligan of Thermock Hold: "Last Man Standing" (Quest2 5026) and the
  challenge "Breakneck Bouncing" (701), Whitevale, Exile (GitHub #2422). The spell knocks him down for 3 s; what he does
  then is up to retail's script (its RavelSignal 7934).

  Three recordings of the live game show it (https://www.youtube.com/watch?v=q0332-JFCUM&t=53,
  https://www.youtube.com/watch?v=CEpBIjHRbdg&t=130, https://www.youtube.com/watch?v=dW2jEQ4te-E&t=1567). One punch is
  enough. Read at ten frames a second in the second one, from the press: it lands after 0.4 s, his nameplate is friendly
  0.1 s later and his health stays full; he is up and gives in with one of five lines after 3.6 s, runs off after 4.2 s
  and is still running after 8.2 s, when the camera turns away.

  He is the world's own: he goes for everybody and is back after the respawn time of his rank (45 to 75 s). Until then
  nobody can punch him again: the spell is refused on a unit it was cast at (its target prerequisite 7162). Chosen
  values: docs/design/designed-values.md, "The Bar Hooligans".
  """
  use BezgelorWorld.Script, spell: 29_093

  alias BezgelorData.Water
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.Thaw

  @world 51
  @hooligans [20_444, 20_445]
  # Friendly to both sides.
  @friendly 219

  # "I'm sorry! I said I'm sorry!", "You got quite an arm there!", "You're way too tough for me! I'm outta here!",
  # "I was just kiddin' around!", "Ahhh!". In the chat as well ("[NPC Say] Bar Hooligan: Ahhh!"), as in the recordings.
  @gives_in [187_599, 187_600, 187_601, 187_602, 187_315]

  @down_ms 500
  @up_ms 3_600
  @runs_ms 4_200
  @gone_ms 8_200

  # Metres of water he runs through.
  @shallow 0.3
  @turns [0, 45, -45, 90, -90, 135, -135, 180]
  # A point every 2 m (`Thaw.way/3`), 32 m in all.
  @points 16

  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    case Enum.find_value(targets, &hooligan(ctx, &1)) do
      nil ->
        :ok

      %{guid: unit, faction: faction} ->
        [
          {:use_unit, player, unit},
          # (no fight, and none of the gestures he makes over his drink)
          {:set_flags, unit, %{never_fights: true}},
          {:timer, {:down, unit}, @down_ms},
          {:timer, {:up, unit}, @up_ms},
          {:timer, {:runs, unit}, @runs_ms, player},
          {:timer, {:gone, unit}, @gone_ms, faction}
        ]
    end
  end

  @impl true
  def on_timer({:down, unit}, _data, _ctx), do: [{:set_faction, unit, @friendly}]

  def on_timer({:up, unit}, _data, _ctx), do: [{:say, unit, {:text_id, Enum.random(@gives_in)}}]

  def on_timer({:runs, unit}, player, ctx) do
    with %{alive?: true, position: from} <- Context.creature(ctx, unit),
         [_ | _] = way <- way(from, (Context.player(ctx, player) || %{position: from}).position) do
      [{:move_path, unit, way, Thaw.speed()}]
    else
      _ -> :ok
    end
  end

  # (he comes back with the faction and the flags he left with)
  def on_timer({:gone, unit}, faction, _ctx),
    do: [{:leave, unit}, {:clear_flags, unit, [:never_fights]}, {:set_faction, unit, faction}]

  def on_timer(_name, _data, _ctx), do: :ok

  @doc """
  Where he runs from `from`: away from the player over the ground for 32 m, the 4 s until he is gone, as a thawed animal
  runs (`BezgelorWorld.Zone.Thaw`), and not into water. Where that way is shorter he turns, and takes the first whole
  one, else the longest. `[]` when there is none: he is gone from where he stands.
  """
  @spec way({number(), number(), number()}, {number(), number(), number()}) :: [
          {float(), float(), float()}
        ]
  def way({x, _, z} = from, {px, _, pz}) do
    away = :math.atan2(x - px + 0.0, z - pz + 0.0)
    runs = Stream.map(@turns, &run(from, away + &1 * :math.pi() / 180.0))
    Enum.find(runs, &(length(&1) == @points)) || Enum.max_by(runs, &length/1)
  end

  # Two runs of a thawed animal one after the other; water ends it.
  defp run({x, y, z} = from, angle) do
    case dry(Thaw.way(@world, from, {x - :math.sin(angle), y, z - :math.cos(angle)})) do
      first when length(first) == @points / 2 ->
        first ++ dry(Thaw.way(@world, List.last(first), from))

      short ->
        short
    end
  end

  defp dry(nil), do: []

  defp dry(way),
    do:
      Enum.take_while(
        way,
        &(not match?({:ok, depth} when depth > @shallow, Water.depth(@world, &1)))
      )

  defp hooligan(ctx, unit) do
    case Context.creature(ctx, unit) do
      %{creature_id: id, alive?: true} = hooligan when id in @hooligans -> hooligan
      _ -> nil
    end
  end
end
