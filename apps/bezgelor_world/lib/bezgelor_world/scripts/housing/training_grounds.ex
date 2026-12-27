defmodule BezgelorWorld.Scripts.Housing.TrainingGrounds do
  @moduledoc """
  The Large Training Grounds (HousingPlugItem 272, a 1x2 plot plug; GitHub #1020). A finished plug stands the Super
  Duper Computer (Creature2 39214) and the SDC-AI (39274) at the end of its platform and the Workbench (46239) on the
  table of its armoury (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research:
  `docs/research/2026-12-23-housing-useful-plugs.md`.

  **From the client tables** (reference):

    * Using the computer (Spell4 41371) shows ActionBarShortcutSet 373: Easy (41361), Normal (41362), Hard (41363)
      and Elite (41364), 10 s apart, and Deactivate (42869). "Just press one of these buttons and terrifying
      holograms will attempt to eviscerate you!", the SDC-AI says.
    * The holograms are twelve Creature2 rows, "Housing - 1x2 Training Area - D2" to "D5", three of each
      difficulty (`foes/1`), hostile, levels 1 to 60 or 99.
    * Using the Workbench (Spell4 45094) shows two bars. Set 419 sets up a dummy, 5 s apart: a simulated Veteran
      Adventure, Prime Dungeon, Genetic Archives, Datascape, Avatus or Robomination boss (`dummy/1`). Set 1658 is
      the raid's buffs (83730, seven auras its own Proxy effects put on the player), its debuffs on the dummies
      (83738; the ten rows of Spell4 83721) and Cancel (45359, which takes both bars away by itself).
    * What each button did beyond that is a signal to retail's server script.

  An archived fan database recorded the older version's Weak and Formidable dummies in the west pit of the
  armoury and its Raid dummy in the east one.

  **Designed** (docs/design/designed-values.md, "Large Training Grounds"): a difficulty brings its three holograms at
  once, on the far side of the platform from the computer, at the level of the player who chose it. They are
  ordinary enemies that stay near the platform and give no loot and no experience. Choosing again replaces them;
  Deactivate removes them and the bar. The workbench's dummy of an adventure or a dungeon stands in the west pit
  and that of a raid in the east one; one replaces another at the same place. The debuffs go on both. The raid's
  buffs, which have no duration, end when the player leaves the residence. Everything else goes with the plug, the
  bars by `BezgelorWorld.Scripts.Housing.PlugBars`. Logs `[Script] TrainingGrounds`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 272
  @computer 39_214
  @workbench 46_239

  @computer_bar 41_371
  @workbench_bar 45_094

  @foes %{
    easy: [39_235, 39_236, 39_237],
    normal: [39_238, 39_239, 39_240],
    hard: [39_241, 39_243, 39_244],
    elite: [39_245, 39_246, 39_247]
  }
  # Offsets from the plot's centre and ground, on the platform (5.1 m up), 17 m from the computer.
  @foe_places [{-5.0, 5.1, -8.0}, {0.4, 5.1, -5.5}, {5.8, 5.1, -8.0}]
  # The most a hologram goes from where it stands before it goes back (m).
  @foe_leash 30.0

  # {Creature2, the pit it stands in}: T-2, T-4, T-7, T-11, T-12 and T-15.
  @dummies %{
    45_110 => {65_806, :west},
    45_111 => {65_807, :west},
    45_112 => {65_805, :east},
    45_114 => {65_803, :east},
    45_115 => {65_804, :east},
    87_328 => {75_287, :east}
  }
  @pits %{west: {-8.0, -0.85, 16.0}, east: {8.0, -0.35, 24.0}}
  # Where a dummy looks: the middle of the armoury.
  @armoury {0.0, 0.0, 12.0}
  @holo_target_faction 1277

  @debuffs Enum.to_list(83_711..83_720)
  @raid_buffs Enum.to_list(83_723..83_729) ++ [83_740]

  @buttons %{
    41_361 => {:foes, :easy},
    41_362 => {:foes, :normal},
    41_363 => {:foes, :hard},
    41_364 => {:foes, :elite},
    42_869 => :deactivate,
    45_110 => {:dummy, 45_110},
    45_111 => {:dummy, 45_111},
    45_112 => {:dummy, 45_112},
    45_114 => {:dummy, 45_114},
    45_115 => {:dummy, 45_115},
    87_328 => {:dummy, 87_328},
    83_738 => :debuffs
  }

  # The plot is 32 m by 64 m: a player anywhere on it is within this of its computer and its workbench (m).
  @plot_reach 60.0

  @doc "The computer's Creature2 id."
  def computer, do: @computer

  @doc "The workbench's Creature2 id."
  def workbench, do: @workbench

  @doc "The Spell4 ids of the two units' bars: the computer's, the workbench's."
  def bars, do: [@computer_bar, @workbench_bar]

  @doc "The three holograms (Creature2 ids) of a difficulty: `:easy`, `:normal`, `:hard` or `:elite`."
  def foes(difficulty), do: Map.fetch!(@foes, difficulty)

  @doc "`{Creature2 id, pit}` of the dummy a button of the workbench (Spell4 id) sets up."
  def dummy(spell4_id), do: Map.fetch!(@dummies, spell4_id)

  @doc "What each button (Spell4 id) of the two units' bars asks of the script."
  def buttons, do: @buttons

  @doc "The ten debuffs (Spell4 ids) of the workbench."
  def debuffs, do: @debuffs

  @doc "The auras (Spell4 ids) of the workbench's raid buffs."
  def raid_buffs, do: @raid_buffs

  # -- the buttons ----------------------------------------------------------------------------------------

  # A button was pressed (`Buttons`).
  @impl true
  def on_signal(:training, %{player: player, button: button}, ctx) do
    case Context.player(ctx, player) do
      %{} = view -> pressed(button, view, ctx)
      nil -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp pressed({:foes, difficulty}, %{position: at} = view, ctx) do
    with %{guid: computer} = unit <- PlugUnits.nearest(ctx, @computer, at, @plot_reach) do
      tag = {:foes, computer}
      computer_at = unit.position
      level = view.level || 1

      spawns =
        for {creature_id, offset} <- Enum.zip(foes(difficulty), @foe_places) do
          place = PlugUnits.place(unit, @plug, :training_computer, offset)

          {:spawn, creature_id, place,
           tag: tag,
           level: level,
           yaw: Telegraph.angle_to(place, computer_at),
           keep_height: true,
           experience: false}
        end

      [
        {:log, :info, "#{view.name} chose #{difficulty} at computer #{computer}"}
        | PlugUnits.despawn(ctx, tag)
      ] ++
        spawns ++
        [
          {:set_flags, {:spawned, tag}, %{no_loot: true, no_experience: true}},
          {:set_leash, {:spawned, tag}, @foe_leash},
          PlugUnits.watch(computer)
        ]
    else
      nil -> :ok
    end
  end

  defp pressed(:deactivate, %{guid: player, position: at}, ctx) do
    foes =
      if unit = PlugUnits.nearest(ctx, @computer, at, @plot_reach),
        do: PlugUnits.despawn(ctx, {:foes, unit.guid}),
        else: []

    foes ++ PlugUnits.put_away(ctx, player, [@computer_bar])
  end

  defp pressed({:dummy, spell4_id}, %{position: at} = view, ctx) do
    with %{guid: bench} = unit <- PlugUnits.nearest(ctx, @workbench, at, @plot_reach) do
      {creature_id, pit} = dummy(spell4_id)
      tag = {:dummy, bench, pit}
      place = PlugUnits.place(unit, @plug, :training_workbench, Map.fetch!(@pits, pit))
      yaw = Telegraph.angle_to(place, PlugUnits.place(unit, @plug, :training_workbench, @armoury))

      [
        {:log, :info, "#{view.name} set up dummy #{creature_id} at workbench #{bench}"}
        | PlugUnits.despawn(ctx, tag)
      ] ++
        [
          {:spawn, creature_id, place,
           tag: tag,
           yaw: yaw,
           faction: @holo_target_faction,
           keep_height: true,
           training_dummy: true},
          PlugUnits.watch(bench)
        ]
    else
      nil -> :ok
    end
  end

  defp pressed(:debuffs, %{position: at}, ctx) do
    with %{guid: bench} <- PlugUnits.nearest(ctx, @workbench, at, @plot_reach) do
      for pit <- Map.keys(@pits),
          dummy <- Context.spawned(ctx, {:dummy, bench, pit}),
          spell <- @debuffs,
          do: {:apply_aura, dummy, spell, dummy}
    else
      nil -> :ok
    end
  end

  # -- the end --------------------------------------------------------------------------------------------

  # The plug is gone (removed, replaced or run down), and what its computer or workbench brought goes too.
  @impl true
  def on_timer({:watch, unit}, _data, ctx),
    do:
      PlugUnits.watched(ctx, unit, [
        {:foes, unit} | for(pit <- Map.keys(@pits), do: {:dummy, unit, pit})
      ])

  def on_timer(_name, _data, _ctx), do: :ok

  # The bars and the raid's buffs stay in the residence.
  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx),
    do: PlugUnits.put_away(ctx, player, [@computer_bar, @workbench_bar | @raid_buffs])

  def on_remove_from_map(_entity, _ctx), do: :ok

  defmodule Buttons do
    @moduledoc """
    The buttons of the computer's and the workbench's bars (`BezgelorWorld.Scripts.Housing.TrainingGrounds`): one
    pressed with its bar shown tells the residence's script.
    """
    use BezgelorWorld.Script,
      spell: [
        41_361,
        41_362,
        41_363,
        41_364,
        42_869,
        45_110,
        45_111,
        45_112,
        45_114,
        45_115,
        87_328,
        83_738
      ]

    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.Housing.TrainingGrounds

    @impl true
    def on_cast(player, spell4_id, _targets, ctx) do
      with %{^spell4_id => button} <- TrainingGrounds.buttons(),
           true <- Enum.any?(TrainingGrounds.bars(), &Context.has_aura?(ctx, player, &1)) do
        [{:signal, :map, :training, %{player: player, button: button}}]
      else
        _ -> :ok
      end
    end
  end
end
