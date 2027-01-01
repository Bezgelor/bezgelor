defmodule BezgelorWorld.Scripts.AugmentAnalyzer do
  @moduledoc """
  "Augmentations for Analysis" (Quest2 7031, Ellevar, Bio-Mech AH47 Complex; GitHub #923): "Set down an Augment Analyzer,
  then kill Augmented Rockside Digclaws within its radius" (QuestObjective 12853, six). The step names TargetGroup 4016
  (32524 and 61520) and nothing else, so every kill counted and no analyzer was needed.

  The client has the parts: Spell4 36863 "Setting Augment Analyzer" (2 s, every 10 s, a RavelSignal to retail's script and
  an effect of 30 s), the unit 33369 "Augment Analyzer", and Spell4 39482 "Augment Analyzer - Q7031 - Telegraph Visual", a
  circle of 15 m for 30 s. No table grants the first. It is the step's quest ability (`BezgelorWorld.Quest.Abilities`,
  `@designed_casts`): its cast sets the unit down where the player stands, with its circle, and a kill within the circle
  counts for everybody who takes quest credit for it.

  Designed (docs/design/designed-values.md, "The Augment Analyzer"): one analyzer a player, whose analyzer it is does not
  matter, and a creature whose body reaches into the circle is in it.
  """
  use BezgelorWorld.Script, map: 22, objectives: [12_853]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Unit

  @quest 7031
  @step 12_853
  @accepted 1
  @augmented [32_524, 61_520]
  @analyzer 33_369
  @circle 39_482
  # TelegraphDamage 2197, the circle of 39482.
  @radius 15.0
  @stands_ms 30_000
  @friendly_to_all 219

  @doc "How long an analyzer stands (ms)."
  def stands_ms, do: @stands_ms

  @impl true
  def on_signal(:analyzer_set, player, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         %{position: at, level: level} <- Context.player(ctx, player) do
      tag = {:analyzer, player}

      # (the complex lies under the ground: the unit keeps the height the player stands at)
      [
        {:despawn, Context.spawned(ctx, tag)},
        {:spawn, @analyzer, at,
         %{tag: tag, faction: @friendly_to_all, level: level, keep_height: true}},
        {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
        {:cast, {:spawned, tag}, @circle, {:spawned, tag}},
        {:timer, tag, @stands_ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:analyzer, _player} = tag, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unit_death(%{creature_id: id, position: at} = unit, _killer, ctx)
      when id in @augmented do
    reach = @radius + Unit.hit_radius(id)

    if Enum.any?(Context.living(ctx, @analyzer), &(Context.distance(&1.position, at) <= reach)) do
      for player <- Map.get(unit, :credited, []),
          Context.quest_state(ctx, player, @quest) == @accepted,
          do: {:advance_objective, player, @step, 1}
    else
      :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defmodule Setting do
    @moduledoc "The quest ability, Spell4 36863, told to the quest's map script (`BezgelorWorld.Scripts.AugmentAnalyzer`)."
    use BezgelorWorld.Script, spell: [36_863]

    @impl true
    def on_cast(player, _spell4_id, _targets, _ctx), do: [{:signal, :map, :analyzer_set, player}]
  end
end
