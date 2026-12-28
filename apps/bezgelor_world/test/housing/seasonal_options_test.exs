defmodule BezgelorWorld.Housing.SeasonalOptionsTest do
  @moduledoc """
  Remodel options that a holiday unlocks: the row's `prerequisiteIdUnlock` asks for the PublicEvent of a live event
  (type 117). They can be bought while the event is on, and only then; one that was bought stays bought. The test
  process is the owner's connection, in the home's own zone.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorDb.Inventory
  alias BezgelorWorld.{Housing, Instances, LiveEvents}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @house 1229
  # HousingWallpaperInfo 243 "Holiday Cheer, For Money!" (Prerequisite 38855, PublicEvent 671, Winterfest).
  @carols 243
  # 188 "Shade's Eve Supernatural" and 189 "Things That Go Bump in the Night" (35911, PublicEvent 648, Shade's Eve).
  @night_sky 188
  @night_music 189
  # A track nothing locks.
  @plain 192
  @price 250_000
  # The longest wait for the zone, whose first tick takes seconds on a busy machine.
  @patience 15_000

  setup do
    previous = Application.fetch_env(:bezgelor_world, :live_event_overrides)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :live_event_overrides, v)
        :error -> Application.delete_env(:bezgelor_world, :live_event_overrides)
      end
    end)

    for event <- ["winterfest", "shades_eve"], do: LiveEvents.override(event, :off)

    {_, owner} = account_with_character()
    {:ok, residence} = Housing.ensure_residence(owner)
    {:ok, _} = Inventory.modify_currency(owner.id, :gold, 10_000_000)
    {:ok, _} = Inventory.modify_currency(owner.id, :renown, 100_000)
    {:ok, owner: owner, rid: residence.id, home: home(residence.id, owner)}
  end

  test "Winterfest's music can be bought while the event is on, and only then", ctx do
    money = gold(ctx)
    assert {:refused, %{music_id: 0}} = remodel(ctx, %{music: @carols})
    assert gold(ctx) == money

    LiveEvents.override("winterfest", :on)
    assert {:taken, %{music_id: @carols}} = remodel(ctx, %{music: @carols})
    assert gold(ctx) == money - @price
  end

  test "bought, it is the residence's after the event too", ctx do
    LiveEvents.override("winterfest", :on)
    assert {:taken, _} = remodel(ctx, %{music: @carols})
    assert {:taken, _} = remodel(ctx, %{music: @plain})
    LiveEvents.override("winterfest", :off)

    money = gold(ctx)
    assert {:taken, %{music_id: @carols}} = remodel(ctx, %{music: @carols})
    assert gold(ctx) == money
  end

  test "each event unlocks its own", ctx do
    LiveEvents.override("shades_eve", :on)
    assert {:refused, _} = remodel(ctx, %{music: @carols})

    assert {:taken, %{sky_wallpaper_id: @night_sky, music_id: @night_music}} =
             remodel(ctx, %{sky: @night_sky, music: @night_music})
  end

  # -- the home -------------------------------------------------------------------------------------

  # The owner in their home's zone: `{zone key, the owner's unit}`.
  defp home(rid, owner) do
    instance_id = 500_000 + System.unique_integer([:positive])

    {:ok, _pid} =
      InstanceSupervisor.start_instance(@house, instance_id, %{
        id: @house,
        name: "Residence test",
        instance: %{owner: {:residence, rid}}
      })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@house, instance_id)
      Instances.force_reset({@house, instance_id})
    end)

    key = {@house, instance_id}

    entity = %Entity{
      guid: EntityId.player(owner.id),
      type: :player,
      name: owner.name,
      level: owner.level,
      position: {1573.5, -707.93, 1322.7},
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(key, entity, owner, self())
    {key, entity.guid}
  end

  # A remodel of the owner's, done: taken or refused, and the residence as it is stored after it.
  defp remodel(%{rid: rid, home: {{world, instance}, guid}}, options) do
    untouched = Map.new(~w(wallpaper roof entryway door sky music ground)a, &{&1, 0})
    request = untouched |> Map.merge(options) |> Map.merge(%{residence: {1, rid}, operation: 1})

    Housing.zone_request(
      %{world_id: world, instance_id: instance, entity_guid: guid},
      {:remodel, request}
    )

    {:ok, _} =
      GenServer.call(Instance.via_tuple(world, instance), {:housing, :summary}, @patience)

    {answer(), Db.get(rid)}
  end

  # A refusal is a ServerHousingResult; a change is the residence, sent to everyone in it.
  defp answer do
    receive do
      {:"$gen_cast", {:send_packet, :server_housing_result, _}} -> :refused
      {:"$gen_cast", {:send_packet, :server_housing_residences, _}} -> :taken
      {:"$gen_cast", _} -> answer()
    after
      1_000 -> :nothing
    end
  end

  defp gold(%{owner: owner}), do: Inventory.get_currency(owner.id, :gold)
end
