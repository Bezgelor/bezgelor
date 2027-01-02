defmodule BezgelorWorld.Scripts.EmberwoodExtinguisher do
  @moduledoc """
  "SWAT: Emberwood Extinguisher" (path mission 1711, Celestion, Exile): "Extinguish burning plant creatures in Emberwood",
  six of TargetGroup 3562: the Frenzied and the Scorched Ashthorns (30416, 30417) and the Scorched Tangleroots (30437).

  From the client tables: the tool (Spell4 34673) sprays a cone for 8 s and once a second casts 34716 at each plant in it.
  34716 only takes the plants' fire off (28384) and shows the foam. Two more spells carry the mission's name, "Calmed
  Ashthorn" 85541 and "Calmed Tangleroot" 85548: each changes the look, the name and the faction of the unit it is cast on
  (219, friendly to all) and takes it away 4 s later. No row casts them, so this script does: a plant the foam reaches
  casts its own on itself, fights no more, and counts for the player who sprayed it.

  Ours (docs/design/designed-values.md): that the first second of foam is enough, and that a plant put out cannot be
  hurt until it is gone. A kill counts as before.
  """
  use BezgelorWorld.Script, spell: 34_716

  alias BezgelorWorld.Script.Context

  @mission 1711
  @calmed %{30_416 => 85_541, 30_417 => 85_541, 30_437 => 85_548}
  # The plant goes 4 s after it is put out (85541's and 85548's DespawnUnit row). A unit due to leave waits up to 5 s for
  # its own casts (`Zone.Instance`), and the same spell's look lasts until it is taken off, so it comes off then.
  # The foam sprays on for 8 s, so the plant is looked at again each second, and it stays put out, and counted, until it
  # has gone. (`@looks`: one that never went burns again.)
  @leaves_ms 4_000
  @gone_ms 5_000
  @look_ms 1_000
  @looks 10

  # The plants put out and not gone yet.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_cast(player, _spell4_id, hit, ctx) do
    out = Context.state(ctx)

    plants =
      for guid <- Enum.uniq(hit),
          guid not in out,
          %{alive?: true, creature_id: id} when is_map_key(@calmed, id) <- [
            Context.creature(ctx, guid)
          ],
          do: {guid, @calmed[id]}

    {Enum.flat_map(plants, &put_out(player, &1)),
     MapSet.union(out, MapSet.new(plants, &elem(&1, 0)))}
  end

  defp put_out(player, {guid, calmed}) do
    [
      {:stop_casting, guid},
      {:set_flags, guid, %{passive: true, stationary: true, invulnerable: true}},
      # (on itself by its guid: `:self` is the unit a script belongs to, and a spell's script belongs to none)
      {:cast, guid, calmed, guid},
      {:path_mission, player, @mission, {:add, 1}},
      {:timer, {:leaves, guid}, @leaves_ms, calmed},
      {:timer, {:gone, guid}, @gone_ms, {guid, @looks}}
    ]
  end

  @impl true
  def on_timer({:leaves, guid}, calmed, _ctx), do: [{:remove_aura, guid, calmed, :any}]

  def on_timer({:gone, _} = name, {guid, looks}, ctx) do
    case Context.creature(ctx, guid) do
      %{alive?: true} when looks > 0 ->
        [{:timer, name, @look_ms, {guid, looks - 1}}]

      # (a plant that comes back keeps its flags: it is to burn and fight again)
      _ ->
        {[{:clear_flags, guid, [:passive, :stationary, :invulnerable]}],
         MapSet.delete(Context.state(ctx), guid)}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
