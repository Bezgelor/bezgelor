defmodule BezgelorWorld.Scripts.ShipDepartments do
  @moduledoc """
  The departments behind the sick bays of the two crashed ships of Western Grimvault (world 1061), 5150 of the
  Widowmaker and YYZ of the Fist of Azrion.

  "The Weapon" (Exile 8105, Dominion 7691): taking it plays the scene in which the paddock's force field goes out
  (`BezgelorWorld.Cinematic.DepartmentWeapon`), and the field (46982, 42455) is open from then on, so that the player can
  get to the beast. No script opened it before. It closes when no player in the world still has the beast to kill and
  nobody is inside the paddock.

  Two recordings of the live game show it (iut8KFnDgkQ from 9:02, Bfzosh-Ny0w from 9:33). Designed: that the field is
  open for everyone while one player fights, and when it closes.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Cinematic.DepartmentWeapon.{BigBaby, XPeriment}
  alias BezgelorWorld.Script.Context

  @accepted 1

  @weapons %{
    8105 => %{field: 46_982, scene: BigBaby},
    7691 => %{field: 42_455, scene: XPeriment}
  }
  @quests Map.keys(@weapons)
  # The field is a wall round the paddock, 41 m from its middle in the client's model: the unit's own place.
  @inside 41.5
  @look_again_ms 3_000
  # The WorldZones of Department 5150 and Department YYZ.
  @departments [2310, 2243]

  @doc "The quests of the two beasts."
  def quests, do: @quests

  # Back in the world with the quest still on (a login, a restart): the field is out, without the scene. So it is for a
  # player who comes back inside the paddock, who could not leave it.
  @impl true
  def on_enter_zone(%{guid: guid}, zone, ctx) do
    Enum.flat_map(@quests, fn quest ->
      cond do
        Context.quest_state(ctx, guid, quest) == @accepted -> [field(quest, :open)]
        zone in @departments and inside?(Context.player(ctx, guid), paddock(quest, ctx)) -> [field(quest, :open), look_again(quest)]
        true -> []
      end
    end)
  end

  @impl true
  def on_quest_state_change(%{guid: guid}, quest, @accepted, old, _ctx)
      when quest in @quests and old != @accepted,
      do: [{:cinematic, guid, @weapons[quest].scene}, field(quest, :open)]

  def on_quest_state_change(%{guid: _}, quest, _new, @accepted, ctx) when quest in @quests,
    do: close(quest, nil, ctx)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    Enum.flat_map(@quests, fn quest ->
      if Context.quest_state(ctx, guid, quest) == @accepted, do: close(quest, guid, ctx), else: []
    end)
  end

  @impl true
  def on_timer({:shut, quest}, _data, ctx), do: close(quest, nil, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  defp field(quest, state), do: {:door, {:creature_id, @weapons[quest].field}, state}

  defp look_again(quest), do: {:timer, {:shut, quest}, @look_again_ms}

  # `leaving`: a player who is on the way out of the world.
  defp close(quest, leaving, ctx) do
    players = for p <- Context.players(ctx), p.guid != leaving, do: p

    if Enum.any?(players, &(Context.quest_state(ctx, &1.guid, quest) == @accepted)) do
      []
    else
      # (Read once a look: finding the unit goes over all of the world's.)
      paddock = paddock(quest, ctx)
      if Enum.any?(players, &inside?(&1, paddock)), do: [look_again(quest)], else: [field(quest, :close)]
    end
  end

  # The middle of the paddock: its field's own place.
  defp paddock(quest, ctx) do
    case Context.creatures(ctx, @weapons[quest].field) do
      [%{position: at} | _] -> at
      [] -> nil
    end
  end

  # (Dead or alive: who is killed as the beast falls has to get out too.)
  defp inside?(%{position: {x, y, z}}, {fx, fy, fz}),
    do: abs(y - fy) < 60.0 and :math.sqrt((x - fx) ** 2 + (z - fz) ** 2) <= @inside

  defp inside?(_player, _paddock), do: false
end
