defmodule BezgelorWorld.Scripts.FruitTrees do
  @moduledoc """
  "Fruit of the Bloom" (challenge 517, Celestion, Verdant Sanctuary; GitHub #982): "Collect Fallen Fruit by shaking Fruit
  Trees in Verdant Sanctuary."

  A tree's activate spell (38445, "Shaking the Fruit Tree") asks the client for its own shaking (ClientSideInteraction 439)
  and has an Activate effect alone, nothing that names what comes down. Jabbithole's users saw the Fallen Fruit (33139, what
  the challenge counts) at 79 places, each within 12 m of one of the 43 captured trees (34462): beside the trunk 2 to 5 m up
  in the air, as it falls, and on the ground 4 to 12 m away, 7 m in the middle.

  A fruit is there for everybody: whoever takes one no longer sees it. Designed (docs/design/designed-values.md, "Fruit of
  the Bloom"): how many come down, how long they lie there, and that a tree answers a player once, until its captured
  respawn time is over.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Script.Context

  @tree 34_462
  @fruit 33_139

  @fruits 3
  @away_m 7.0
  @lies_ms 60_000
  # The captured trees' respawn time.
  @again_ms 300_000

  @doc "How many fruits a shaken tree drops."
  def fruits, do: @fruits

  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @tree, guid: tree}, :activate, ctx) do
    use = {player, tree}
    shaken = Context.state(ctx)

    if MapSet.member?(shaken, use) do
      :ok
    else
      tag = {:fruit, use}

      {[
         {:spawn, @fruit, {:around, tree, @away_m, :rand.uniform() * 2 * :math.pi()},
          %{tag: tag, count: @fruits, ground: true}},
         {:keep_used, player, tree},
         in_use(use, true),
         {:timer, tag, @lies_ms},
         {:timer, {:again, use}, @again_ms}
       ], MapSet.put(shaken, use)}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:fruit, _use} = tag, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:again, use}, _data, ctx),
    do: {[in_use(use, false)], MapSet.delete(Context.state(ctx), use)}

  def on_timer(_name, _data, _ctx), do: :ok

  defp in_use({player, tree}, used?),
    do: {:packet, player, %ServerUnitInUse{unit_id: tree, in_use: used?}}
end
