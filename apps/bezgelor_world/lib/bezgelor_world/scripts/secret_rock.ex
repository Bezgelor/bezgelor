defmodule BezgelorWorld.Scripts.SecretRock do
  @moduledoc """
  The hidden pathway of "Blood for Brew" (7176, Dominion) and "Revenge on the Rocks" (7180, Exile): from the edge of
  Slushstill Plateau down to Merciless Mek's secret tasting lab (Malgrave, world 1061). GitHub #3642 (player report
  3994): the Secret Rock did its step and no path appeared.

  A Secret Rock (Creature2 35186) stands at each end. A use of either ("Revealing Hidden Pathway", 0.5 s) brings five
  slabs of rock between the two, the Secret Stepstones (35183, a Platform unit): steps down of about 5 to 7 m, which a
  player jumps from one to the next. The captures hold the rocks and none of the slabs, and no client table names a
  place for them. Two recordings from the retail servers show them:
  [A](https://www.youtube.com/watch?v=uXxhM7Rkci8&t=1780) (used at 29:44.3) and
  [B](https://www.youtube.com/watch?v=PsMPumgQ570&t=2230) (37:14). Their places and facings are measured from five
  frames of the two, the cameras solved from the rocks and the map's own props; the drawn outlines agree to about half
  a metre.

  In A all five stand 10 s after the use and none does 53 s after it. Two of the client's explorer platforms name a
  time, "30 sec" and "60 sec" (49966, 49967), so the slabs stand for `open_ms/0`, 30 s. Designed
  (docs/design/designed-values.md, "The hidden pathway of Slushstill Plateau"): that time, that a use while they stand
  starts it again, and that everybody near sees them (each recording has one player alone). The rocks stay in view and
  can be used again (`rock?/1`), as in both recordings.

  Logs `[SecretRock]`.
  """
  use BezgelorWorld.Script, map: 1061

  require Logger

  alias BezgelorWorld.Script.Context

  @rock 35_186
  @stepstone 35_183
  @platform 11
  @open_ms 30_000

  # From the upper rock to the lower one: position and yaw.
  @stepstones [
    {{1292.68, -925.53, 4279.16}, 0.20},
    {{1279.94, -930.74, 4283.92}, 0.97},
    {{1279.37, -935.58, 4291.18}, 3.06},
    {{1278.17, -942.48, 4299.43}, 0.32},
    {{1271.78, -947.99, 4306.46}, 2.69}
  ]

  @doc "The slabs of the pathway, from the upper rock to the lower one: `[{position, yaw}]`."
  def stepstones, do: @stepstones

  @doc "How long the pathway stands after a rock's last use (ms)."
  def open_ms, do: @open_ms

  @doc "Is it a Secret Rock? It stays before a player who has used it (`BezgelorWorld.Zone.Instance`)."
  @spec rock?(non_neg_integer()) :: boolean()
  def rock?(creature_id), do: creature_id == @rock

  @impl true
  def on_activate(player, %{creature_id: @rock}, kind, ctx) when kind != :scan do
    Logger.info("[SecretRock] #{Map.get(player, :name)} reveals the pathway")

    [
      {:timer, :pathway, @open_ms}
      | if(Context.spawned(ctx, :stepstone) == [], do: slabs(), else: [])
    ]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:pathway, _data, _ctx), do: [{:despawn, {:spawned, :stepstone}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp slabs do
    for {position, yaw} <- @stepstones do
      {:spawn, @stepstone, position,
       entity_type: @platform, keep_height: true, yaw: yaw, tag: :stepstone}
    end
  end

  defmodule Mek do
    @moduledoc """
    Merciless Mek (34862) in his lab, the kill step of both quests. What he shouts as a fight starts and as he dies are
    the texts of his Creature2ActionText row (532, each with a chance of 100 %), in a speech bubble; the recordings of
    `BezgelorWorld.Scripts.SecretRock` have 385665 as the fight starts and 385667 as he dies. The row's lines over a
    player he killed are `Victim`'s.

    He walks about his lab: he stands in two places 8 m apart as the two recordings come to him, and Jabbithole's 67
    sightings lie round the kill step's marker, all but one within 8 m of it. The round, its speed and its rests are
    designed.
    """
    use BezgelorWorld.Script, creature: 34_862

    @lines %{
      fight: [385_664, 385_665, 385_666],
      death: [385_667],
      victim: [385_668, 385_669]
    }

    # On Jabbithole's sightings; the height is the ground's.
    @round [
      {1246.0, -945.29, 4365.9},
      {1249.0, -945.3, 4369.0},
      {1246.0, -945.3, 4373.0},
      {1241.0, -945.3, 4373.0},
      {1239.0, -945.3, 4370.0},
      {1239.0, -945.3, 4367.0},
      {1242.0, -945.3, 4364.5}
    ]
    @speed 2.0
    @rest_ms 4_000

    @doc "His lines (text ids): `%{fight: [...], death: [...], victim: [...]}`, one of each said."
    def lines, do: @lines

    @doc "The points of his round."
    def round, do: @round

    @impl true
    def on_load(_ctx),
      do: [{:patrol, :self, @round, speed: @speed, pause_ms: @rest_ms, ground: true}]

    @impl true
    def on_enter_combat(_target, _ctx), do: say(:fight)

    @impl true
    def on_death(_killer, _ctx), do: say(:death)

    defp say(moment), do: [{:say, :self, {:line, Enum.random(@lines[moment])}}]
  end

  defmodule Victim do
    @moduledoc "What Merciless Mek says over a player he killed (Creature2ActionText 532, `OnKill`)."
    use BezgelorWorld.Script, map: 1061

    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.SecretRock.Mek

    @mek 34_862

    @impl true
    def on_unit_death(%{type: :player}, killer, ctx) when is_integer(killer) do
      case Context.creature(ctx, killer) do
        %{creature_id: @mek} -> [{:say, killer, {:line, Enum.random(Mek.lines().victim)}}]
        _ -> :ok
      end
    end

    def on_unit_death(_unit, _killer, _ctx), do: :ok
  end
end
