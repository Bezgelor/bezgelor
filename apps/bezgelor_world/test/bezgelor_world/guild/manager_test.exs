defmodule BezgelorWorld.Guild.ManagerTest do
  @moduledoc """
  The guild manager against the database with fake connections: registering,
  inviting, promotions, kicks and disbanding persist, deliver their packets and
  survive a reload (a server restart); guild chat reaches the right members.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2, credits: 1]

  alias BezgelorDb.Guilds
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorWorld.Guild.{Chat, Manager, Result}
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.Presence
  alias BezgelorWorld.SocialCase

  @moduletag :database

  @standard %{
    background: %{id: 4, ramps: [0, 0, 0]},
    foreground: %{id: 5, ramps: [0, 0, 0]},
    scan_lines: %{id: 6, ramps: [0, 0, 0]}
  }

  setup do
    SocialCase.start_db()
    Manager.reload()
    on_exit(fn -> Manager.reload() end)

    a = online("Alpha")
    b = online("Beta")
    c = online("Gamma")
    {:ok, a: a, b: b, c: c}
  end

  # A player (Dominion, level 20, 100 000 credits) online with a fake connection.
  defp online(prefix) do
    p = player(prefix, faction_id: 166, level: 20, credits: 500_000)
    tag = p.character.id
    pid = SocialCase.login(p.character, tag)
    Manager.login(p.character, pid)
    Manager.sync()
    Map.merge(p, %{tag: tag, pid: pid, id: p.character.id, name: p.character.name})
  end

  defp register(p, name \\ "Tank Commanders", overrides \\ %{}) do
    Manager.register(
      p.id,
      Map.merge(
        %{
          type: 1,
          name: name,
          master_title: "Boss",
          council_title: "Officer",
          member_title: "Grunt",
          standard: @standard,
          alternate_cost: false,
          fee: 100_000
        },
        overrides
      )
    )

    Manager.sync()
  end

  defp op(p, gid, operation, attrs \\ %{}) do
    Manager.operation(
      p.id,
      Map.merge(%{guild: {1, gid}, rank: 0, data: 0, text: "", operation: operation, operation_number: 0}, attrs)
    )

    Manager.sync()
  end

  defp opcodes(p, ms \\ 150), do: p.tag |> SocialCase.packets(ms) |> Enum.map(&elem(&1, 0))

  defp guild_id(p), do: p.id |> Manager.guild_ids() |> hd()

  defp join(inviter, invitee, gid) do
    op(inviter, gid, :member_invite, %{text: invitee.name})
    Manager.invite_response(invitee.id, true)
    Manager.sync()
  end

  test "registering charges the fee, creates the guild and tells the founder", %{a: a} do
    before = credits(a)
    register(a)

    gid = guild_id(a)
    assert credits(a) == before - 100_000
    assert %{type: 1, name: "Tank Commanders", leader_id: id, members: [id]} = Manager.guild(gid)
    assert id == a.id

    opcodes = opcodes(a)
    assert :server_guild_result in opcodes
    assert :server_guild_join in opcodes
    assert :server_guild_roster in opcodes
    assert :server_guild_member_change in opcodes
    assert :server_guild_nameplate_change in opcodes
    # The client is told the purse after the fee.
    assert :server_combat_reward in opcodes

    row = Guilds.get(gid)
    assert row.data.background_part_id == 4
    assert Enum.map(row.ranks, & &1.name) |> Enum.sort() == ["Boss", "Grunt", "Officer"]
    assert Manager.nameplate(a.id) == gid
    assert Manager.nameplate_info(a.id) == {"Tank Commanders", 1}
  end

  test "a character with no guild gets an empty init at login and none on a re-entry", %{a: a} do
    assert :server_guild_init in opcodes(a)

    # A teleport's re-entry on the same connection: the client kept its list.
    Manager.login(a.character, a.pid)
    Manager.sync()
    refute :server_guild_init in opcodes(a)
  end

  test "a founder without the fee gets a result and no guild", %{a: a} do
    register(a, "Poor Guild", %{fee: 10_000_000})
    assert Manager.guild_ids(a.id) == []
    assert Guilds.get_by_name(1, "Poor Guild") == nil
    expected = Social.encode(%P.Result{id: 0, result: Result.code(:not_enough_credits)})
    packets = SocialCase.packets(a.tag)
    assert {:server_guild_result, ^expected} = Enum.find(packets, &(elem(&1, 0) == :server_guild_result))
    # Nothing was taken, so the purse is not sent.
    refute Enum.any?(packets, &(elem(&1, 0) == :server_combat_reward))
  end

  test "a duplicate name is refused for the second founder", %{a: a, b: b} do
    register(a)
    register(b)
    assert Manager.guild_ids(b.id) == []
    assert Guilds.list(search: "tank") |> length() == 1
  end

  test "invite, accept, promote, kick, quit, with chat reaching the right members", %{a: a, b: b, c: c} do
    register(a)
    gid = guild_id(a)
    SocialCase.packets(a.tag)

    # B is invited and accepts
    op(a, gid, :member_invite, %{text: b.name})
    assert :server_guild_invite in opcodes(b)
    SocialCase.packets(a.tag)
    Manager.invite_response(b.id, true)
    Manager.sync()
    assert Manager.guild_ids(b.id) == [gid]
    assert b.id in Manager.guild(gid).members
    # The guild goes to the one who joins; the others hear of the new member.
    assert :server_guild_join in opcodes(b)
    told = opcodes(a)
    assert :server_guild_member_change in told
    refute :server_guild_join in told
    assert Guilds.get(gid).members |> length() == 2

    # B is a member (rank 9): guild chat works, officer chat does not
    guild_chat = fn sender, type, text ->
      Chat.send_text(Presence.get(sender.id), type, gid, text, [])
    end

    join(a, c, gid)
    SocialCase.packets(a.tag)
    SocialCase.packets(b.tag)
    SocialCase.packets(c.tag)

    assert :ok = guild_chat.(b, 15, "hello guild")
    assert :server_chat in opcodes(a)
    assert :server_chat in opcodes(c)
    assert {:error, :not_guild_officer} = guild_chat.(b, 16, "officers only")
    assert :ok = guild_chat.(a, 16, "officer line")
    refute :server_chat in opcodes(c)
    assert {:error, :not_in_guild} = guild_chat.(online("Outsider"), 15, "hi")

    # promote B to council: officer chat opens
    op(a, gid, :member_promote, %{text: b.name})
    assert :ok = guild_chat.(b, 16, "now I'm an officer")

    # kick C: they are told, the guild forgets them, chat closes
    op(a, gid, :member_remove, %{text: c.name})
    assert Manager.guild_ids(c.id) == []
    assert :server_guild_remove in opcodes(c)
    assert {:error, :not_in_guild} = guild_chat.(c, 15, "can you hear me")

    # B quits
    op(b, gid, :member_quit)
    assert Manager.guild_ids(b.id) == []
    assert Guilds.get(gid).members |> length() == 1
  end

  test "a deleted character leaves its guilds", %{a: a, b: b} do
    register(a)
    gid = guild_id(a)
    join(a, b, gid)
    assert b.id in Manager.guild(gid).members

    Manager.character_deleted(b.id)
    Manager.sync()

    assert Manager.guild_ids(b.id) == []
    assert Manager.guild(gid).members == [a.id]
    assert Guilds.get(gid).members |> length() == 1
  end

  test "disband removes the guild everywhere and frees the name", %{a: a, b: b} do
    register(a)
    gid = guild_id(a)
    join(a, b, gid)
    SocialCase.packets(b.tag)

    op(a, gid, :disband)
    assert Manager.guild(gid) == nil
    assert Manager.guild_ids(b.id) == []
    assert Manager.nameplate(b.id) == nil
    assert :server_guild_remove in opcodes(b)

    row = Guilds.get(gid)
    assert row.deleted_at
    assert row.original_name == "Tank Commanders"
    register(b, "Tank Commanders")
    assert Manager.guild_ids(b.id) != []
  end

  test "a guild with anything in its bank can't be disbanded by its leader", %{a: a} do
    register(a)
    gid = guild_id(a)
    {:ok, _} = Guilds.adjust_money(gid, 100)
    op(a, gid, :disband)
    assert Manager.guild(gid)
    refute Guilds.get(gid).deleted_at
  end

  test "a perk that has no effect yet is refused in chat, and the influence stays", %{a: a} do
    register(a)
    gid = guild_id(a)
    :ok = Manager.admin_influence(gid, 500_000, "gm")
    opcodes(a)

    # The Guild Influence Enhancer, then the first bank tab.
    op(a, gid, :purchase_perk, %{data: 10})
    assert :server_chat in opcodes(a)
    assert %{data: %{influence: 500_000}, perks: []} = Guilds.get(gid)

    op(a, gid, :purchase_perk, %{data: 36})
    refute :server_chat in opcodes(a)
    assert %{data: %{influence: 400_000}, perks: [%{perk_id: 36}]} = Guilds.get(gid)
  end

  test "everything survives a restart", %{a: a, b: b} do
    register(a)
    gid = guild_id(a)
    join(a, b, gid)
    op(a, gid, :message_of_the_day, %{text: "Raid at 8"})
    op(a, gid, :rank_add, %{rank: 4, text: "Scouts", data: 0x800})
    op(b, gid, :edit_player_note, %{text: "healer"})
    op(a, gid, :member_promote, %{text: b.name})

    Manager.reload()

    state = Manager.state()
    guild = state.guilds[gid]
    assert guild.motd == "Raid at 8"
    assert guild.ranks[4].name == "Scouts"
    assert guild.members[b.id].note == "healer"
    assert guild.members[b.id].rank == 4
    assert guild.leader_id == a.id
    assert state.affiliation[a.id] == gid
    assert Manager.guild(gid).members |> Enum.sort() == Enum.sort([a.id, b.id])

    # and the player logging in again gets the init packet with the guild
    SocialCase.packets(b.tag)
    Manager.logout(b.id)
    Manager.login(b.character, b.pid)
    Manager.sync()
    assert :server_guild_init in opcodes(b)
  end

  test "a change that can't be saved is dropped and the requester told", %{a: a} do
    register(a)
    gid = guild_id(a)
    SocialCase.packets(a.tag)

    # spending more influence than the guild has makes the transaction fail
    Manager.add_influence(gid, 1_000)
    Manager.sync()
    {:ok, 0} = Guilds.spend_influence(gid, Guilds.get(gid).data.influence)

    # the cached influence says 1000, the database says 0: the spend fails
    assert Manager.state().guilds[gid].influence == 1000

    Manager.set_standard(a.id, gid, %{@standard | background: %{id: 7, ramps: [0, 0, 0]}})
    Manager.sync()

    assert Manager.state().guilds[gid].standard.background == 4
    assert :server_guild_result in opcodes(a)
    assert Guilds.get(gid).data.background_part_id == 4
  end

  test "levelling up and logging out are seen by the guild", %{a: a, b: b} do
    register(a)
    gid = guild_id(a)
    join(a, b, gid)
    SocialCase.packets(a.tag)

    Manager.level_changed(b.id, 25)
    Manager.sync()
    assert :server_guild_member_change in opcodes(a)

    Manager.logout(b.id, b.pid)
    Manager.sync()
    assert :server_guild_member_change in opcodes(a)
  end

  test "bank history is asked for with a request", %{a: a} do
    register(a)
    gid = guild_id(a)
    {:ok, _} = Guilds.transaction(fn -> Guilds.insert_event(gid, %{type: 1000, character_id: a.id, amount: 50, at: DateTime.utc_now()}) end)
    SocialCase.packets(a.tag)

    op(a, gid, :request_bank_log, %{data: 1000})
    assert :server_guild_event_log in opcodes(a)

    op(a, gid, :request_event_log)
    assert :server_guild_event_log in opcodes(a)
  end

  test "each log tells the age of its lines as days before now", %{a: a} do
    register(a)
    gid = guild_id(a)
    SocialCase.packets(a.tag)
    at = DateTime.add(DateTime.utc_now(), -3 * 3_600, :second)

    # Repairs, credits, an item of the first tab.
    for {type, log} <- [{2000, 2000}, {1000, 1000}, {100_000, 100_000}] do
      {:ok, _} =
        Guilds.transaction(fn ->
          Guilds.insert_event(gid, %{type: type, character_id: a.id, amount: 50, at: at})
        end)

      op(a, gid, :request_bank_log, %{data: log})
      payload = SocialCase.expect(a.tag, :server_guild_event_log)

      # Guild 14 + 64 bits, bank log 1, count 32; the line: id 64, type 17, four values of 64.
      reader = PacketReader.new(payload)
      {:ok, _guild, reader} = PacketReader.read_bits(reader, 14 + 64 + 1)
      assert {:ok, 1, reader} = PacketReader.read_bits(reader, 32)
      {:ok, _id, reader} = PacketReader.read_bits(reader, 64)
      assert {:ok, ^type, reader} = PacketReader.read_bits(reader, 17)
      {:ok, _values, reader} = PacketReader.read_bits(reader, 4 * 64)
      {:ok, days, _reader} = PacketReader.read_float32(reader)

      assert_in_delta days, -3 / 24, 0.01
    end
  end
end
