defmodule BezgelorWorld.Scripts.AugmentationCaseStudy do
  @moduledoc """
  Augmentation Case Study (Quest2 7635, Exo-Site 14, Algoroc; GitHub #4361): "Use Belle's Recording Console to summon Bolt to
  the Beta Cage", and to the Gamma and the Delta Cage. The steps were done and no Bolt came.

  What the client has: the consoles (Creature2 37594, 37596, 37598) cast Spell4 40566 "Summon Bolt", whose effects do the steps
  (13909, 13910, 13911) and nothing else; one Bolt for each cage (37542, 37543, 37544, "Belle Walker's Bot"), a scanbot; and
  three lines of his, by their text ids beside the quest's own. No capture has a Bolt and no table says where he stands, how
  long he stays, or which line belongs to which cage.

  With a console's step done its Bolt stands inside the cage's ring, between the console and the prisoner, for the player who
  summoned him alone. He turns to the prisoner and scans it twice (Spell4 45403, the look of the scientist's own scanbot), says
  what he thinks of the data, and is gone.

  Designed (docs/design/designed-values.md, "Quests"); no recording of the scene has been read.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Path.Scientist
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit

  @quest 7635

  # Index of the console's step => its Bolt, where he stands (the floor of the client's map), the prisoner he scans and where
  # the capture has it, and what he says.
  @cages %{
    # Beta: "Oh, yes. Belle will certainly want to know about this."
    1 => %{
      bolt: 37_542,
      at: {4535.2, -1099.03, -4129.1},
      prisoner: 35_135,
      cage: {4537.9, -1098.8, -4131.8},
      line: 347_272
    },
    # Gamma: "Subjects here exhibit more violent behaviors, it seems."
    3 => %{
      bolt: 37_543,
      at: {4503.2, -1097.14, -4259.5},
      prisoner: 35_133,
      cage: {4506.0, -1096.6, -4261.1},
      line: 347_273
    },
    # Delta: "I don't think Belle will be pleased by this data, despite how interesting it is."
    5 => %{
      bolt: 37_544,
      at: {4704.2, -1077.75, -4295.4},
      prisoner: 23_988,
      cage: {4708.6, -1077.6, -4295.7},
      line: 347_275
    }
  }
  @steps Map.keys(@cages)

  # Ms from each part of the visit to the next: he comes, the scans (2 s each), his line, he goes.
  @arrives_ms 1_000
  @scan_ms 2_500
  @reads_ms 5_000
  # How far from its captured place the prisoner may have wandered.
  @cage_radius 12.0

  @unhurt %{
    passive: true,
    invulnerable: true,
    untargetable: true,
    stationary: true,
    never_fights: true,
    no_loot: true,
    no_experience: true
  }

  @doc "The visits: the index of a console's step => its Bolt, his place, the prisoner and his line."
  def cages, do: @cages

  @impl true
  def on_objective_update(%{guid: player}, @quest, step, progress, ctx)
      when step in @steps and progress > 0 do
    %{bolt: id, at: at, cage: cage} = @cages[step]

    clear(ctx, player) ++
      [
        {:spawn, id, at,
         only_for: player,
         tag: {:bolt, player},
         yaw: BossKit.yaw_toward(at, cage),
         keep_height: true,
         credit: false},
        {:set_flags, bolt(player), @unhurt},
        next(player, @arrives_ms, {:scan, step})
      ]
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:bolt, player}, part, ctx) do
    if Context.spawned(ctx, {:bolt, player}) == [], do: :ok, else: part(part, player, ctx)
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: clear(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp part({:scan, step}, player, ctx),
    do: scan(ctx, player, step) ++ [next(player, @scan_ms, {:again, step})]

  defp part({:again, step}, player, ctx),
    do: scan(ctx, player, step) ++ [next(player, @scan_ms, {:reads, step})]

  defp part({:reads, step}, player, _ctx),
    do: [{:say, bolt(player), {:line, @cages[step].line}}, next(player, @reads_ms, :goes)]

  defp part(:goes, player, _ctx), do: [{:despawn, bolt(player)}]

  defp scan(ctx, player, step) do
    %{prisoner: id, cage: cage} = @cages[step]

    case Enum.find(
           Context.living(ctx, id),
           &(Context.distance(&1.position, cage) <= @cage_radius)
         ) do
      %{guid: prisoner} -> [{:cast, bolt(player), Scientist.scan_visual_spell(), prisoner}]
      nil -> []
    end
  end

  defp next(player, ms, part), do: {:timer, {:bolt, player}, ms, part}
  defp bolt(player), do: {:spawned, {:bolt, player}}

  defp clear(ctx, player) do
    gone =
      if Context.spawned(ctx, {:bolt, player}) == [], do: [], else: [{:despawn, bolt(player)}]

    [{:cancel_timer, {:bolt, player}} | gone]
  end
end
