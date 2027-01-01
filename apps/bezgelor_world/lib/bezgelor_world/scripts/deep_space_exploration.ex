defmodule BezgelorWorld.Scripts.DeepSpaceExploration do
  @moduledoc """
  Deep Space Exploration (world 2188, a shiphand for level 33 and up; Jabbithole calls its event "Deep Space Disappearance"):
  NexusForever `DeepSpaceExplorationMapScript`, an `EventBaseContentMapScript` for public event 447, with the rest as designed
  in `docs/research/2026-10-13-shiphands.md`.

  The mission: the Galactic Observer is abducted by the Steelfin's ship, the Steel Serpent. Restore life support while the ship
  stands on end, go through the airlock hatch into the Steel Serpent, stop its lasers, free the specimens, fight through the
  Steelfin, infiltrate Captain Rotfin's quarters and kill him, rescue the crew, sabotage the cortex and reach the escape hatch;
  back aboard the Galactic Observer (now upside down) open the engine valves, kill Riptide the Stone Serpent, and re-stabilise
  the ship; the crew thank you at the Starlab. The optional objectives (Engineer Clamp's parts and workbench, clogging the
  engines, freezing eight Terramaws, Irontide the Venom Snake, the 50 minute timer) make the medal.
  The Ikthian guns in the hall are one more, beside the medal (`DeepSpaceExploration.IkthianGun`).
  """
  use BezgelorWorld.Scripts.Shiphand, world: 2188, event: 447, name: "Deep Space Exploration"
end

defmodule BezgelorWorld.Scripts.DeepSpaceExploration.Event do
  @moduledoc """
  Deep Space Exploration's public event 447: each phase's creatures come in as its step begins, and the instance document's `shiphand` block
  does the rest (`BezgelorWorld.Scripts.Shiphand.phase/3`).
  """
  use BezgelorWorld.Scripts.Shiphand.Phases, world: 2188, event: 447
end

defmodule BezgelorWorld.Scripts.DeepSpaceExploration.Doors do
  @moduledoc """
  Deep Space Exploration's doors that open for who comes near (issue 3748), on the Galactic Observer and the Steel
  Serpent, as the instance document's `shiphand` block says (`BezgelorWorld.Scripts.Shiphand.Doors`). The others stand
  open from the start.
  """
  use BezgelorWorld.Scripts.Shiphand.Doors, world: 2188
end

defmodule BezgelorWorld.Scripts.DeepSpaceExploration.IkthianGun do
  @moduledoc """
  The Ikthian guns in the Steel Serpent's hall (objective 4687, optional, five of them).

  The client's rows do the gun: using one (Creature2 69770) puts its bar up (78967) and takes the unit away; the bar's
  button (78959) casts one of three at a hostile target, a rage, a weakness or a bleeding, and the bar goes. What counts is
  not in the rows (the objective is of type Script): each shot that hits one of the Steelfin of the hall's own step (1846).
  """
  use BezgelorWorld.Script, spell: 78_959

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.Context

  @event 447
  @forces 1846
  @guns 4687

  @impl true
  def on_cast(_player, _spell4_id, hit, ctx) do
    steelfin = Definitions.get(@event).credit[@forces].kill

    hit_ids = for guid <- hit, %{creature_id: id} <- [Context.creature(ctx, guid)], do: id

    if Enum.any?(hit_ids, &(&1 in steelfin)),
      do: [{:public_event, :advance, @event, @guns, 1}],
      else: :ok
  end
end
