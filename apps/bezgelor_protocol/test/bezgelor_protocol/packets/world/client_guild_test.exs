defmodule BezgelorProtocol.Packets.World.ClientGuildTest do
  @moduledoc """
  Reader tests for the client's guild messages, built from the layouts of the
  client's pack functions (docs/community/protocol/families/guilds.md and the
  decompiled senders): each payload is written bit by bit here, then read.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter, as: W
  alias BezgelorProtocol.Packets.World.ClientGuild

  defp bytes(writer), do: W.to_binary(W.flush_bits(writer))

  defp identity(w, id), do: w |> W.write_bits(1, 14) |> W.write_uint64(id)

  defp operation(op, rank, data, text, guild \\ 7) do
    W.new()
    |> identity(guild)
    |> W.write_uint32(rank)
    |> W.write_uint64(data)
    |> W.write_wide_string(text)
    |> W.write_bits(op, 6)
    |> bytes()
  end

  defp part(w, id, ramps),
    do: Enum.reduce([id | ramps], w, &W.write_bits(&2, &1, 14))

  describe "ClientGuildOperation (0x04B1)" do
    test "an invite names the player" do
      assert {:ok, m} = ClientGuild.read(:client_guild_operation, operation(8, 0, 0, "Robot"))
      assert m.guild == {1, 7}
      assert m.operation == :member_invite
      assert m.text == "Robot"
    end

    test "rank operations carry the rank index and the permission mask" do
      assert {:ok, m} = ClientGuild.read(:client_guild_operation, operation(4, 3, 0x1980, ""))
      assert %{operation: :rank_permissions, rank: 3, data: 0x1980} = m
      assert {:ok, %{operation: :rank_add, rank: 4, text: "Scouts"}} =
               ClientGuild.read(:client_guild_operation, operation(2, 4, 0, "Scouts"))
    end

    test "every operation the client sends has a name" do
      for {n, name} <- [
            {1, :disband},
            {5, :nominate_or_vote},
            {10, :member_quit},
            {11, :roster_request},
            {21, :make_leader},
            {23, :bank_tab_permissions},
            {24, :withdrawal_limit_change},
            {25, :purchase_perk},
            {27, :message_of_the_day},
            {28, :edit_player_note},
            {29, :tax_update},
            {30, :repair_limit_change},
            {31, :request_bank_log},
            {32, :request_event_log},
            {33, :additional_info},
            {34, :guild_rename},
            {35, :recruitment_description},
            {36, :recruitment_demand},
            {37, :guild_classification},
            {38, :recruitment_min_level},
            {39, :set_my_recruitment_availability},
            {41, :plot_reservation},
            {42, :plot_reservation_removal}
          ] do
        assert {:ok, %{operation: ^name}} =
                 ClientGuild.read(:client_guild_operation, operation(n, 0, 0, ""))
      end
    end

    test "an operation number nobody knows is reported as such" do
      assert {:ok, %{operation: {:unknown, 63}}} =
               ClientGuild.read(:client_guild_operation, operation(63, 0, 0, ""))
    end

    test "a cut-short payload is an error" do
      payload = operation(8, 0, 0, "Robot")
      assert {:error, _} = ClientGuild.read(:client_guild_operation, binary_part(payload, 0, 10))
    end

    test "perk activation and bank tab rename share the body" do
      assert {:ok, %{operation: :activate_perk, data: 27}} =
               ClientGuild.read(:client_guild_perk_activate, operation(26, 0, 27, ""))

      assert {:ok, %{operation: :bank_tab_rename, data: 1, text: "Mats"}} =
               ClientGuild.read(:client_guild_bank_tab_rename, operation(22, 0, 1, "Mats"))
    end

    test "operation numbers map both ways" do
      assert ClientGuild.operation_number(:member_remove) == 9
      assert ClientGuild.operation(9) == :member_remove
    end
  end

  describe "ClientGuildRegister (0x0481)" do
    test "type, name, three titles, the holomark and the cost choice" do
      payload =
        W.new()
        |> W.write_uint32(1234)
        |> W.write_bits(1, 4)
        |> W.write_wide_string("Tank Commanders")
        |> W.write_wide_string("Boss")
        |> W.write_wide_string("Officer")
        |> W.write_wide_string("Grunt")
        |> part(4, [0, 0, 0])
        |> part(5, [1, 2, 3])
        |> part(6, [0, 0, 0])
        |> W.write_bits(0, 1)
        |> bytes()

      assert {:ok, m} = ClientGuild.read(:client_guild_register, payload)
      assert m.unit_id == 1234
      assert m.type == 1
      assert m.name == "Tank Commanders"
      assert {m.master_title, m.council_title, m.member_title} == {"Boss", "Officer", "Grunt"}
      assert m.standard.background.id == 4
      assert m.standard.foreground == %{id: 5, ramps: [1, 2, 3]}
      assert m.standard.scan_lines.id == 6
      refute m.alternate_cost
    end
  end

  test "ClientGuildInviteResponse (0x0490)" do
    assert {:ok, %{accepted: true}} =
             ClientGuild.read(:client_guild_invite_response, bytes(W.write_bits(W.new(), 1, 1)))

    assert {:ok, %{accepted: false}} =
             ClientGuild.read(:client_guild_invite_response, bytes(W.write_bits(W.new(), 0, 1)))
  end

  test "ClientGuildHolomarkUpdate (0x010C): three hidden flags and the distance" do
    payload = bytes(Enum.reduce([1, 0, 1, 1], W.new(), &W.write_bits(&2, &1, 1)))

    assert {:ok, %{left_hidden: true, right_hidden: false, back_hidden: true, near: true}} =
             ClientGuild.read(:client_guild_holomark_update, payload)
  end

  test "ClientGuildStandardModify (0x04A6) and SetStandard (0x04CF)" do
    payload =
      W.new()
      |> identity(7)
      |> part(4, [0, 0, 0])
      |> part(5, [0, 0, 0])
      |> part(6, [0, 0, 0])
      |> bytes()

    assert {:ok, %{guild: {1, 7}, standard: %{background: %{id: 4}}}} =
             ClientGuild.read(:client_guild_standard_modify, payload)

    assert {:ok, %{standard: %{scan_lines: %{id: 6}}}} =
             ClientGuild.read(:client_guild_set_standard, payload)
  end

  describe "bank messages" do
    test "ClientGuildBankTransaction (0x0471): a move inside the bank" do
      payload =
        W.new()
        |> identity(7)
        |> W.write_uint64(11)
        |> W.write_uint64(0)
        |> W.write_bits(100, 9)
        |> W.write_uint32(3)
        |> W.write_bits(101, 9)
        |> W.write_uint32(8)
        |> W.write_uint32(5)
        |> bytes()

      assert {:ok, m} = ClientGuild.read(:client_guild_bank_transaction, payload)
      assert %{source_guid: 11, dest_guid: 0, location: {100, 3}, location2: {101, 8}, count: 5} = m
    end

    test "ClientGuildBankTransaction2 (0x0473): a deposit names the inventory as the source" do
      payload =
        W.new()
        |> identity(7)
        |> W.write_uint64(0)
        |> W.write_uint64(555)
        |> W.write_bits(0, 18)
        |> W.write_bits(100, 9)
        |> W.write_uint32(2)
        |> W.write_bits(1, 9)
        |> W.write_uint32(6)
        |> W.write_bits(0, 1)
        |> W.write_uint32(0)
        |> bytes()

      assert {:ok, m} = ClientGuild.read(:client_guild_bank_transaction2, payload)
      assert %{bank_guid: 0, inventory_guid: 555, dest: {100, 2}, source: {1, 6}} = m
      assert m.count == 0
      refute m.first_free_slot
    end

    test "ClientGuildBankMoneyTransaction (0x04A8): the amount is signed, a deposit is negative" do
      payload = W.new() |> identity(7) |> W.write_uint64(2000) |> bytes()
      assert {:ok, %{amount: 2000}} = ClientGuild.read(:client_guild_bank_money_transaction, payload)

      deposit = W.new() |> identity(7) |> W.write_uint64(18_446_744_073_709_549_616) |> bytes()
      assert {:ok, %{amount: -2000}} = ClientGuild.read(:client_guild_bank_money_transaction, deposit)
    end

    test "ClientGuildBankTabOpen (0x0477)" do
      payload = W.new() |> identity(7) |> W.write_bits(4, 9) |> bytes()
      assert {:ok, %{guild: {1, 7}, tab: 4}} = ClientGuild.read(:client_guild_bank_tab_open, payload)
    end
  end

  test "ClientRecruitmentGuildSubscribe (0x076F)" do
    assert {:ok, %{subscribe: true}} =
             ClientGuild.read(:client_recruitment_guild_subscribe, bytes(W.write_bits(W.new(), 1, 1)))
  end

  test "ClientCastGuildBossToken (0x094F): the warparty, the token's item and the client's cast id" do
    payload = W.new() |> identity(7) |> W.write_bits(20_857, 18) |> W.write_bits(77, 32) |> bytes()

    assert {:ok, %{guild: {1, 7}, item_id: 20_857, client_cast_id: 77}} =
             ClientGuild.read(:client_cast_guild_boss_token, payload)
  end

  test "ClientWarPartyBossTokensRequest (0x0956)" do
    payload = W.new() |> identity(7) |> bytes()
    assert {:ok, %{guild: {1, 7}}} = ClientGuild.read(:client_war_party_boss_tokens_request, payload)
  end
end
