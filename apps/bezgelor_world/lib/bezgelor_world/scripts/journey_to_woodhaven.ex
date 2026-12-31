defmodule BezgelorWorld.Scripts.JourneyToWoodhaven do
  @moduledoc """
  "Journey to Woodhaven" (Quest2 6805, the Shrine of the Guardian in Celestion; GitHub #1295): what retail's server script
  ran, as two recordings show it (https://www.youtube.com/watch?v=Locb3H-F3X4, 0:04 to 1:32, and
  https://www.youtube.com/watch?v=UAxCB21ogxQ); docs/design/designed-values.md, "Journey to Woodhaven".

  The quest's objectives, by index: 0 the call at the shrine (11577, the quest ability 35424), 1 "Climb onto the Greenbough
  Guardian's back" (11578, Creature2 31734), 2 the ride to Woodhaven (11579, whose TargetGroup holds 47728).

    * **The call.** Nobody stands at the shrine until the ability is used there. Then a Greenbough Guardian breaks out of the
      ground at the step's marker, for the player who called and nobody else, who has Spell4 46158 "Summoned Greenbough
      Guardian" while it is there: the ability's own cast prerequisite (19492) refuses it meanwhile, and its button is dark.
    * **The climb** takes the player off at once on the Guardian's route (`BezgelorWorld.VehicleRoutes`), under the scene
      "Forest Fights Back" (`BezgelorWorld.Cinematic.ForestFightsBack`).
    * **Again.** The button stays until the hand-in, and the client has the texts for a second call: "You have left the area.
      You will need to summon another Greenbough Guardian at the Shrine of the Guardian" (508718) and "Summon another
      Greenbough Guardian ... if you would like to travel to Woodhaven now" (508619). So a Guardian whose player leaves the
      shrine, the zone or the quest goes, and whoever has climbed one already is brought the quest's other one, 47728, the
      same giant by name, model and display: it takes them the same way, without the scene (our choice).
  """
  use BezgelorWorld.Script, map: [51]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Cinematic.ForestFightsBack
  alias BezgelorWorld.Script.Context

  @quest 6805
  @climb 1
  @under_way [1, 2]

  @guardian 31_734
  @another 47_728
  # The climb's marker, WorldLocation2 24672: the middle of the shrine's ring, where the recording has it come up.
  @shrine {1568.969, -879.082, -3033.37}
  # The WorldZone of the shrine, which the ability's Spell4Base asks for.
  @shrine_zone 2839

  @summoned 46_158
  @left_the_area 508_718

  @impl true
  def on_signal(:guardian_called, player, ctx) do
    if Context.quest_state(ctx, player, @quest) in @under_way and
         Context.riding(ctx, player) == nil and
         standing(ctx, player) == [] do
      climbed? = Enum.at(Context.quest_objectives(ctx, player, @quest) || [], @climb, 0) >= 1

      [
        {:spawn, if(climbed?, do: @another, else: @guardian), @shrine,
         only_for: player, tag: {:guardian, player}, birth: true},
        {:set_flags, {:spawned, {:guardian, player}},
         %{passive: true, invulnerable: true, stationary: true}},
        {:apply_aura, player, @summoned}
      ]
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: player}, %{creature_id: creature_id}, :activate, ctx)
      when creature_id in [@guardian, @another],
      do:
        gone(ctx, player) ++
          if(creature_id == @guardian, do: [{:cinematic, player, ForestFightsBack}], else: [])

  def on_activate(_player, _unit, _how, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: player}, zone, ctx) when zone not in [0, @shrine_zone] do
    case gone(ctx, player) do
      [] ->
        :ok

      actions ->
        actions ++ [{:packet, player, ServerStoryPanelCustomShow.new(:urgent, @left_the_area)}]
    end
  end

  def on_enter_zone(_player, _zone, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new not in @under_way,
    do: gone(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: gone(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp standing(ctx, player), do: Context.spawned(ctx, {:guardian, player})

  defp gone(ctx, player) do
    if standing(ctx, player) == [],
      do: [],
      else: [{:despawn, {:spawned, {:guardian, player}}}, {:remove_aura, player, @summoned}]
  end

  defmodule Call do
    @moduledoc """
    The quest ability, Spell4 35424 "Q6805 - Summoning Witchgiant", told to the quest's map script
    (`BezgelorWorld.Scripts.JourneyToWoodhaven`).
    """
    use BezgelorWorld.Script, spell: [35_424]

    @impl true
    def on_cast(player, _spell4_id, _targets, _ctx),
      do: [{:signal, :map, :guardian_called, player}]
  end
end
