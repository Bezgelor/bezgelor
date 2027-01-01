defmodule BezgelorWorld.Housing.DecorUseTest do
  @moduledoc """
  Decor that is used itself: the player sits on a sofa, a lamp or a gate changes for everyone in the home, and a mailbox
  is one the mail system knows. The unit
  of such a decor is bound to it (`Housing.Props.used_as/1`, `Zone.HousingProps`), as the captured benches of the world
  are to their props: an unbound one has the invisible man's model, without a seat and without states, and the client
  never asked to sit on it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Packets.World.{ClientEntityInteractChair, ServerEntityCreate}
  alias BezgelorWorld.Handler.{ChairHandler, MailHandler}
  alias BezgelorWorld.{CreatureViewers, Housing, Instances}
  alias BezgelorWorld.Housing.{Mannequins, Props}
  alias BezgelorWorld.Zone.{Creatures, HousingProps, Instance, InstanceSupervisor}

  @residence_world 1229

  # HousingDecorInfo rows: Sofa Bench (Blue), a lamp, a gate, a decor used without a spell; then a mailbox, a house
  # door, a mannequin, a T-2 Holo-Target, a candy bowl (a quest's, whose model happens to have a seat), a Shade Trap
  # (its spell and `Scripts.Housing.ContainmentUnit` are its use).
  @sofa 168
  @lamp 67
  @gate 837
  @fountain 2494
  @mailbox 476
  # The seven mailboxes: Aurin, Exile, Drakken, Dominion, Chua, and the Exile's and the Chua's other models.
  @mailboxes [476, 477, 478, 479, 480, 809, 1446]
  @door 26
  @mannequin 726
  @holo_target 1782
  @candy_bowl 1809
  @shade_trap 1807

  # HousingPlotInfo `worldSocketId` of the house's plot (index 0) of property 35.
  @property 35
  @house_socket 1159

  @stat_stand_state 12
  @state0 3
  @state1 4

  describe "what using a decor does" do
    test "a seat is sat on, a lamp and a gate switch, a mailbox is one, and the rest is only the place of its unit" do
      used_as = &Props.used_as(Data.decor(&1))

      assert used_as.(@sofa) == :sit
      for id <- [@lamp, @gate, @fountain], do: assert(used_as.(id) == :switch, "decor #{id}")

      for id <- @mailboxes, do: assert(used_as.(id) == :mailbox, "decor #{id}")

      for id <- [@door, @mannequin, @holo_target, @candy_bowl, @shade_trap],
          do: assert(used_as.(id) == nil, "decor #{id}")
    end

    test "every decor whose unit is a chair is a seat" do
      usable =
        for %{creature2IdActiveProp: c} = d <- Data.decor_list(), c > 0, c != 0xFFFFFFFF, do: d

      by = Enum.group_by(usable, &Props.used_as/1, & &1.id)

      assert Enum.sort(by.sit) ==
               Enum.sort(for d <- usable, ChairHandler.chair?(d.creature2IdActiveProp), do: d.id)

      assert length(by.sit) == 51
      assert length(by.switch) == 113
      assert Enum.sort(by.mailbox) == @mailboxes
    end
  end

  describe "the unit a player is sent" do
    test "a seat's and a switch's are the decor's own: its id and the socket of the house's plot" do
      state = home([decor(41, @sofa), decor(42, @lamp)])

      for id <- [41, 42] do
        packet = create(state, id)
        assert {packet.active_prop_id, packet.socket_id} == {id, @house_socket}
        # Simple, as the captured benches and as Creature2 has it.
        assert packet.entity_type == 10
        # Seen only where the client has no such decor.
        assert packet.display_info == 21_780
      end
    end

    test "a mailbox's is a mailbox, of the decor's own" do
      state = home(for {info, id} <- Enum.with_index(@mailboxes, 41), do: decor(id, info))

      for {info, id} <- Enum.with_index(@mailboxes, 41) do
        packet = create(state, id)
        # MailBox, as the captured mailboxes and as Creature2 has it.
        assert packet.entity_type == 12, "decor #{info}"
        assert {packet.active_prop_id, packet.socket_id} == {id, @house_socket}, "decor #{info}"
        assert packet.display_info == 21_780, "decor #{info}"
        assert stand_state(packet) == nil, "decor #{info}"
      end
    end

    test "any other decor's unit is bound to nothing" do
      others = [@door, @mannequin, @holo_target, @candy_bowl, @shade_trap]
      state = home(for {info, id} <- Enum.with_index(others, 1), do: decor(id, info))

      for {info, id} <- Enum.with_index(others, 1) do
        packet = create(state, id)
        assert (packet.active_prop_id || 0) == 0, "decor #{info}"
        assert packet.entity_type == 0, "decor #{info}"
        # (a mannequin's holds its pose)
        pose = if info == @mannequin, do: Mannequins.stand_state()
        assert stand_state(packet) == pose, "decor #{info}"
      end
    end

    test "a switch starts in State0, and is created in the state it was left in" do
      state = home([decor(41, @sofa), decor(42, @lamp)])
      unit = HousingProps.unit_of(state, 42)
      assert stand_state(create(state, 42)) == @state0
      # A seat has no states.
      assert stand_state(create(state, 41)) == nil

      state = HousingProps.used(state, unit)
      assert stand_state(create(state, 42)) == @state1
      state = HousingProps.used(state, unit)
      assert stand_state(create(state, 42)) == @state0
    end

    test "a lamp that is on stays on when it is moved, and a new one is off" do
      state = home([decor(42, @lamp)])
      state = HousingProps.used(state, HousingProps.unit_of(state, 42))
      before = HousingProps.unit_of(state, 42)

      moved = %{42 => decor(42, @lamp, position: {5.0, 0.0, 5.0}), 43 => decor(43, @lamp)}
      state = HousingProps.reconcile(put_in(state.housing.residence.decor, moved))

      assert HousingProps.unit_of(state, 42) != before
      assert stand_state(create(state, 42)) == @state1
      assert stand_state(create(state, 43)) == @state0
    end

    test "using a seat, a unit that is no decor or one that is gone changes nothing" do
      state = home([decor(41, @sofa)])
      assert HousingProps.used(state, HousingProps.unit_of(state, 41)) == state
      assert HousingProps.used(state, 999_999) == state
    end
  end

  describe "in the home's zone" do
    setup do
      {_, host} = account_with_character()
      {_, guest} = account_with_character()
      {:ok, residence} = Housing.ensure_residence(host)
      {:ok, _} = Db.insert_decor(residence.id, Enum.map([@sofa, @lamp, @fountain, @mailbox], &placed/1))
      key = zone(residence.id)

      {:ok, units} =
        GenServer.call(Instance.via_tuple(elem(key, 0), elem(key, 1)), {:housing, :props})

      by_info = Map.new(Db.load(residence.id).decor, &{&1.decor_info_id, units[&1.id]})
      at = Instance.get_creature(key, by_info[@sofa]).entity.position
      {:ok, key: key, host: host, guest: guest, units: by_info, at: at}
    end

    test "a player sits on the sofa, and the others see it",
         %{key: key, units: %{@sofa => sofa}} = ctx do
      me = join(key, ctx.host, forwarder(:host), ctx.at)
      join(key, ctx.guest, forwarder(:guest), ctx.at)

      {world, instance} = key

      session = %{
        world_id: world,
        instance_id: instance,
        entity_guid: me,
        entity: %{position: ctx.at}
      }

      state =
        ChairHandler.interact(%{session_data: session}, %ClientEntityInteractChair{
          chair_unit_id: sofa
        })

      assert state.session_data[:chair] == sofa

      for who <- [:host, :guest],
          do:
            assert_receive(
              {^who, :server_unit_set_chair, <<^me::little-32, ^sofa::little-32, _::bits>>},
              2_000
            )
    end

    test "the lamp goes on for everyone when its cast is done, and off at the next use",
         %{key: key, units: %{@lamp => lamp}} = ctx do
      {host, guest} = {forwarder(:host), forwarder(:guest)}
      me = join(key, ctx.host, host, ctx.at)
      join(key, ctx.guest, guest, ctx.at)
      # A real connection notes itself as a viewer of each unit it is sent.
      for pid <- [host, guest], do: CreatureViewers.add(lamp, pid)

      for {state, cast} <- [{@state1, 1}, {@state0, 2}] do
        Instance.activate_unit(key, me, lamp, :cast, cast)

        for who <- [:host, :guest],
            do:
              assert_receive(
                {^who, :server_entity_stand_state,
                 <<^lamp::little-32, _::4, ^state::4, _::binary>>},
                8_000
              )

        assert Instance.get_creature(key, lamp).door_open == (state == @state1)
      end
    end

    test "a decor without a spell of its own switches on the plain use",
         %{key: key, units: %{@fountain => fountain}} = ctx do
      me = join(key, ctx.host, forwarder(:host), ctx.at)
      Instance.activate_unit(key, me, fountain, :plain)
      wait_until(fn -> Instance.get_creature(key, fountain).door_open end, 2_000)
    end

    test "mail can be sent and taken at the mailbox, and not from across the plot",
         %{key: {world, instance}, units: %{@mailbox => mailbox, @sofa => sofa}, at: {x, y, z}} do
      session = &%{world_id: world, instance_id: instance, entity: %{position: &1}}

      # With attachments the client names the mailbox; without, it names none.
      assert MailHandler.mailbox_in_range?(session.({x + 3.0, y, z}), mailbox)
      assert MailHandler.any_mailbox_in_range?(session.({x + 3.0, y, z}))
      refute MailHandler.mailbox_in_range?(session.({x + 3.0, y, z}), sofa)

      refute MailHandler.mailbox_in_range?(session.({x + 40.0, y, z}), mailbox)
      refute MailHandler.any_mailbox_in_range?(session.({x + 40.0, y, z}))
    end
  end

  # -- a home without its zone -------------------------------------------------------------------------------------------

  defp decor(id, info, opts \\ []) do
    Map.merge(
      %{
        id: id,
        decor_info_id: info,
        decor_type: 4,
        hook_index: 0,
        plot_index: 0x7FFF_FFFF,
        scale: 1.0,
        position: {1.0, 0.0, 2.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        parent_id: 0,
        colour_shift: 0
      },
      Map.new(opts)
    )
  end

  defp home(decor) do
    HousingProps.reconcile(%{
      housing: %{
        residence: %{id: 7, property_info_id: @property, decor: Map.new(decor, &{&1.id, &1})}
      },
      zone_creatures: Creatures.new(@residence_world),
      player_info: %{}
    })
  end

  defp create(state, decor_id) do
    state.zone_creatures.creatures[HousingProps.unit_of(state, decor_id)]
    |> Creatures.view_state()
    |> ServerEntityCreate.from_creature()
  end

  defp stand_state(%ServerEntityCreate{stats: stats}) do
    case List.keyfind(stats, @stat_stand_state, 0) do
      {_id, _type, value} -> value
      nil -> nil
    end
  end

  # -- a home's zone and its players -------------------------------------------------------------------------------------

  defp placed(info) do
    %{
      decor_info_id: info,
      decor_type: 4,
      plot_index: 0x7FFF_FFFF,
      scale: 1.0,
      x: 117.0,
      y: 7.5,
      z: -101.0,
      qx: 0.0,
      qy: 0.0,
      qz: 0.0,
      qw: 1.0
    }
  end

  defp zone(rid) do
    instance_id = 500_000 + System.unique_integer([:positive])

    {:ok, _pid} =
      InstanceSupervisor.start_instance(@residence_world, instance_id, %{
        id: @residence_world,
        name: "Residence test",
        instance: %{owner: {:residence, rid}}
      })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@residence_world, instance_id)
      Instances.force_reset({@residence_world, instance_id})
    end)

    key = {@residence_world, instance_id}
    _ = Instance.info(key)
    key
  end

  defp join(key, character, connection, position) do
    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(key, entity, character, connection)
    entity.guid
  end

  # A connection that hands the test what it is sent.
  defp forwarder(tag) do
    test = self()
    spawn_link(fn -> forward(test, tag) end)
  end

  defp forward(test, tag) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
      _ -> :ok
    end

    forward(test, tag)
  end
end
