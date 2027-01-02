defmodule BezgelorWorld.Scripts.SabotagedTanks do
  @moduledoc """
  The Exile tanks of "Heavy Armor" (5583, Megatech Station, Crimson Isle): the player's "Sabotage" (Spell4 35719,
  "Q5583 - Custom Activate") puts a charge on a Hellfire Tank (24255) or a Vindicator Tank (24452), whose Damage row
  destroys the tank 3 s later. Until then a story panel counts down for the player: "3..." as the bar ends, "2..." and
  "1..." a second apart, and then the blast.

  Seen in two recordings of the live game: CutenessDoom, 2016-11-27 (https://www.youtube.com/watch?v=YA0Gyn870aI&t=509,
  both tanks) and BezScemy (https://www.youtube.com/watch?v=4UHJH34Y1OU&t=2253, in a fight). Nothing in the client's
  tables ties a panel to the spell (no visual of 35719, none of its effect rows): retail's script sent it. Which of the
  equal texts it named is not known (docs/design/designed-values.md, "The sabotaged tanks of Heavy Armor").

  With the charge on it the tank is in use (`ServerUnitInUse`): the client takes its golden highlight and the prompt
  "Sabotage" away, as they go with the end of the bar in the recording.

  A tank has one countdown at a time, for the player whose charge was on it first, and none once it is destroyed.
  """
  use BezgelorWorld.Script, spell: [35_719]

  alias BezgelorProtocol.Packets.World.{
    ServerStoryPanelCustomShow,
    ServerStoryPanelHide,
    ServerUnitInUse
  }

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.UnitEffects

  @tanks [24_255, 24_452]
  # {ms after the use, LocalizedText}: the texts of StoryPanel 1330 to 1332 (windowTypeId 1, durationMS 1000).
  @countdown [{0, 106_576}, {1_000, 106_578}, {2_000, 106_579}]
  @panel_ms 1_000
  # Spell4Effects 104399, delayTime.
  @fuse_ms 3_000
  # A tank that still stands as its SetBusy ends (the row has no duration) can be used again: the player left the zone
  # in the 3 s, and the blast was lost.
  @free_ms UnitEffects.default_busy_ms()

  # The state: tank => when its charge goes off.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  # (`targets`: the units the cast hit, so a use from out of reach starts nothing)
  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    now = Context.now(ctx)
    charged = Map.filter(Context.state(ctx), fn {_tank, goes_off} -> goes_off > now end)

    case Enum.find(targets, &(tank?(ctx, &1) and not is_map_key(charged, &1))) do
      nil ->
        {[], charged}

      tank ->
        count =
          Enum.flat_map(@countdown, fn
            {0, text} -> panel(player, text)
            {ms, text} -> [{:timer, {:count, tank, text}, ms, player}]
          end)

        {in_use(ctx, tank, true) ++ [{:timer, {:free, tank}, @free_ms, player} | count],
         Map.put(charged, tank, now + @fuse_ms)}
    end
  end

  @impl true
  def on_timer({:count, tank, text}, player, ctx),
    do: if(tank?(ctx, tank), do: panel(player, text), else: :ok)

  def on_timer({:free, tank}, _player, ctx),
    do: if(tank?(ctx, tank), do: in_use(ctx, tank, false), else: :ok)

  # To every player who has the tank before them: it is in use for all of them.
  defp in_use(ctx, tank, in_use?) do
    for %{guid: player} <- Context.players(ctx),
        Context.sees?(ctx, player, tank),
        do: {:packet, player, %ServerUnitInUse{unit_id: tank, in_use: in_use?}}
  end

  defp tank?(ctx, guid),
    do: match?(%{creature_id: id, alive?: true} when id in @tanks, Context.creature(ctx, guid))

  # (The panel before is closed first, as in `Scripts.ObjectPanels`: its timer would close the new one.)
  defp panel(player, text) do
    show = ServerStoryPanelCustomShow.new(:default, text, duration_ms: @panel_ms)
    [{:packet, player, %ServerStoryPanelHide{}}, {:packet, player, show}]
  end
end
