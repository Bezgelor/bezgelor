defmodule BezgelorProtocol.ClientOracle.MailPacketsTest do
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    NetworkItem,
    ServerMailAvailable,
    ServerMailItemDeprecation,
    ServerMailResult,
    ServerMailTakeAttachment,
    ServerMailUnavailable,
    ServerPlayerInfoBasicResponse
  }

  defp check(module, packet) do
    payload = ClientOracle.encode(module, packet)
    opcode = module.opcode()
    assert :ok = ClientOracle.accepts?(opcode, payload)

    assert {:error, _} =
             ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))
  end

  defp player_mail(id, extra \\ %{}) do
    Map.merge(
      %{
        mail_id: id,
        sender_type: 0,
        subject: "Hello there",
        message: "Here is the stuff I promised you.",
        from_creature_id: 0,
        currency_sent_amount: 0,
        cost_on_delivery_amount: 0,
        expiry_days: 29.5,
        flags: 0,
        sender: {1, 101},
        attachments: []
      },
      extra
    )
  end

  describe "ServerMailAvailable" do
    test "empty inbox", do: check(ServerMailAvailable, %ServerMailAvailable{new_mail: false})

    test "a text mail" do
      check(ServerMailAvailable, %ServerMailAvailable{new_mail: true, mails: [player_mail(1)]})
    end

    test "a mail with credits, COD, attachments and flags" do
      check(ServerMailAvailable, %ServerMailAvailable{
        new_mail: true,
        mails: [
          player_mail(7, %{
            currency_sent_amount: 123_456,
            flags: 0x0A,
            attachments: [
              %{item_id: 12_345, stack_count: 3, charges: 2},
              %{item_id: 1, stack_count: 1}
            ]
          }),
          player_mail(8, %{cost_on_delivery_amount: 5_000, attachments: [%{item_id: 99}]})
        ]
      })
    end

    test "a crafted, engraved item: its circuit, power core, multipliers and runes" do
      item = %{
        item_id: 81_698,
        circuit: %{"props" => [34, 32, 33, 0, 0], "mults" => [1.0625, 1.0, 1.0], "core" => 82_657},
        runes: %{"slots" => [4, 2, 1, 6], "installed" => [78_240, 0, 0, 0]}
      }

      attachment = Map.put(NetworkItem.state_fields(item), :stack_count, 1)
      assert attachment.core_item_id == 82_657
      assert attachment.glyphs == [78_240, 0, 0, 0]

      check(ServerMailAvailable, %ServerMailAvailable{
        new_mail: true,
        mails: [player_mail(9, %{attachments: [attachment, %{item_id: 1, stack_count: 1}]})]
      })
    end

    test "system mail from a creature and from a GM, with localized text ids" do
      check(ServerMailAvailable, %ServerMailAvailable{
        new_mail: false,
        mails: [
          player_mail(2, %{
            sender_type: 1,
            from_creature_id: 12_345,
            sender: {0, 0},
            subject: "",
            message: "",
            subject_string_id: 5_000,
            body_string_id: 5_001
          }),
          player_mail(3, %{sender_type: 2, sender: {1, 0x4000_0000_0000_0001}})
        ]
      })
    end

    test "long text takes the 15-bit length form" do
      long = String.duplicate("Ünïcode text. ", 40)

      check(ServerMailAvailable, %ServerMailAvailable{
        new_mail: true,
        mails: [player_mail(4, %{subject: String.slice(long, 0, 140), message: long})]
      })
    end

    test "ten attachments" do
      attachments = for i <- 1..10, do: %{item_id: 1000 + i, stack_count: i}

      check(ServerMailAvailable, %ServerMailAvailable{
        mails: [player_mail(5, %{attachments: attachments})]
      })
    end
  end

  describe "ServerMailAvailable in parts" do
    # A very full mailbox goes out in several messages (ServerMailAvailable.split/2); the client
    # parses each on its own, so the first, one in the middle and the last are checked.
    defp split_mails do
      for id <- 1..700,
          do: player_mail(id, %{attachments: [%{item_id: 1000 + id, stack_count: 1}]})
    end

    test "the first, a middle and the last part of a split list" do
      packets = ServerMailAvailable.split(split_mails(), true)
      count = length(packets)
      assert count > 2

      for index <- [0, div(count, 2), count - 1] do
        check(ServerMailAvailable, Enum.at(packets, index))
      end
    end
  end

  describe "the small mail messages" do
    for {action, name} <- [{1, "send"}, {2, "take cash"}, {3, "pay COD"}, {5, "delete"}] do
      test "ServerMailResult #{name}" do
        check(ServerMailResult, %ServerMailResult{
          action: unquote(action),
          mail_id: 42,
          result: :ok
        })
      end
    end

    test "ServerMailResult carries an error" do
      check(ServerMailResult, %ServerMailResult{
        action: 1,
        mail_id: 0,
        result: :mail_cannot_find_player
      })
    end

    test "ServerMailTakeAttachment" do
      check(ServerMailTakeAttachment, %ServerMailTakeAttachment{
        mail_id: 77,
        result: :ok,
        index: 2
      })

      check(ServerMailTakeAttachment, %ServerMailTakeAttachment{
        mail_id: 77,
        result: :item_inventory_full,
        index: 0
      })
    end

    test "ServerMailUnavailable",
      do: check(ServerMailUnavailable, %ServerMailUnavailable{mail_id: 9})

    test "ServerMailItemDeprecation" do
      check(ServerMailItemDeprecation, %ServerMailItemDeprecation{mail_ids: [1, 2, 3]})
      check(ServerMailItemDeprecation, %ServerMailItemDeprecation{mail_ids: [5]})
    end
  end

  # The client's decoded struct (hex of its in-memory layout), so values are
  # checked, not only the number of bits consumed.
  defp decoded(module, packet) do
    {:ok, %{struct: hex}} =
      ClientOracle.unpack(module.opcode(), ClientOracle.encode(module, packet))

    Base.decode16!(hex, case: :lower)
  end

  describe "the client decodes the values we send" do
    test "ServerMailResult" do
      assert <<3::little-32, _::32, 0x1122334455667788::little-64, 0x40::little-32, _::binary>> =
               decoded(ServerMailResult, %ServerMailResult{
                 action: 3,
                 mail_id: 0x1122334455667788,
                 result: :mail_busy
               })
    end

    test "ServerMailTakeAttachment" do
      assert <<0x1122334455667788::little-64, 0x42::little-32, 7::little-32>> =
               decoded(ServerMailTakeAttachment, %ServerMailTakeAttachment{
                 mail_id: 0x1122334455667788,
                 result: :mail_no_attachment,
                 index: 7
               })
    end

    test "ServerMailUnavailable" do
      assert <<0x1122334455667788::little-64>> =
               decoded(ServerMailUnavailable, %ServerMailUnavailable{mail_id: 0x1122334455667788})
    end
  end

  describe "a mailbox entity (ServerEntityCreate, EntityType 12)" do
    alias BezgelorProtocol.Packets.World.ServerEntityCreate

    defp mailbox_state(spawn_extra \\ %{}) do
      %{
        entity: %BezgelorCore.Entity{
          guid: 0x4000_0002,
          type: :creature,
          name: "Mailbox",
          level: 1,
          position: {4324.9, -751.5, -5674.7},
          rotation: {1.0, 0.0, 0.0},
          health: 10,
          max_health: 10,
          creature_id: 10_956,
          faction: 219
        },
        template: %{display_info: 24_454, max_health: 10, level: 1, faction: :neutral},
        ai: BezgelorCore.AI.new({4324.9, -751.5, -5674.7}, wander_enabled: false),
        spawn_def:
          Map.merge(
            %{
              entity_type: 12,
              creature_id: 10_956,
              display_info: 24_454,
              faction1: 219,
              faction2: 219
            },
            spawn_extra
          ),
        world_id: 426
      }
    end

    test "is written with the mailbox model: the creature id alone, no unit stats" do
      packet = ServerEntityCreate.from_creature(mailbox_state())
      assert packet.entity_type == 12
      assert packet.stats == []
      assert packet.properties == []
      assert packet.create_flags == 0

      payload = ClientOracle.encode(ServerEntityCreate, packet)
      assert :ok = ClientOracle.accepts?(:server_entity_create, payload)

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_entity_create,
                 binary_part(payload, 0, byte_size(payload) - 4)
               )
    end

    test "with the stats captured at its spawn" do
      state =
        mailbox_state(%{stat_overrides: [%{stat_id: 10, value: 1.0}, %{stat_id: 15, value: 1.0}]})

      packet = ServerEntityCreate.from_creature(state)
      assert Enum.map(packet.stats, &elem(&1, 0)) == [10, 15]

      assert :ok =
               ClientOracle.accepts?(
                 :server_entity_create,
                 ClientOracle.encode(ServerEntityCreate, packet)
               )
    end

    test "the model is 18 bits, so it differs from a creature's 26" do
      mailbox =
        ClientOracle.encode(ServerEntityCreate, ServerEntityCreate.from_creature(mailbox_state()))

      creature =
        ClientOracle.encode(
          ServerEntityCreate,
          ServerEntityCreate.from_creature(put_in(mailbox_state().spawn_def.entity_type, 0))
        )

      refute mailbox == creature
    end
  end

  describe "ServerPlayerInfoBasicResponse (a mail sender's name)" do
    test "a character" do
      check(ServerPlayerInfoBasicResponse, %ServerPlayerInfoBasicResponse{
        realm_id: 1,
        id: 101,
        name: "Tester",
        faction: 167
      })
    end

    test "not found" do
      check(ServerPlayerInfoBasicResponse, %ServerPlayerInfoBasicResponse{
        result_code: 1,
        realm_id: 1,
        id: 999
      })
    end
  end
end
