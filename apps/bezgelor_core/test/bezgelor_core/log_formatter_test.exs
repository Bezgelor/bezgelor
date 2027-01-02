defmodule BezgelorCore.LogFormatterTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.LogFormatter
  alias BezgelorCore.LogFormatter.JSON

  @ts {{2026, 10, 11}, {7, 4, 44, 767}}

  describe "console format" do
    test "a line without context has no separator" do
      assert LogFormatter.format(:info, "hello", @ts, []) == "2026-10-11 07:04:44.767 [info] hello\n"
    end

    test "user context, then zone, service and script" do
      line =
        LogFormatter.format(:warning, "[Loot] refused", @ts,
          account: "a@b.c",
          char: "Tester",
          conn_id: "c1",
          zone_id: 3,
          instance_id: 2,
          service: :mail,
          script: "Kraggar"
        )

      assert line ==
               "2026-10-11 07:04:44.767 [warning] [Loot] refused | a@b.c, Tester, c1, zone=3/2, svc=mail, script=Kraggar\n"
    end

    test "a zone without an instance, and chardata messages" do
      assert LogFormatter.format(:info, ["a", [?b]], @ts, zone_id: 5) ==
               "2026-10-11 07:04:44.767 [info] ab | zone=5\n"
    end
  end

  describe "JSON format" do
    defp decode(iodata), do: iodata |> IO.iodata_to_binary() |> String.trim_trailing("\n") |> Jason.decode!()

    test "the request of a crash is left out, with the code of a mailed link in its path" do
      iodata = JSON.format(:error, "crashed", @ts, conn: %{request_path: "/a-mailed-link/code-7"}, request_id: "r1")

      assert %{"message" => "crashed", "request_id" => "r1"} = decode(iodata)
      refute IO.iodata_to_binary(iodata) =~ "code-7"
    end

    test "one object per line with the feature tag and every metadata key" do
      iodata =
        JSON.format(:info, "[Mail] sent 2 items", @ts,
          zone_id: 3,
          instance_id: 1,
          character_id: 42,
          char: "Tester",
          pid: self(),
          mfa: {BezgelorWorld.Mail, :send, 3},
          time: 1_760_166_284_767_123,
          gl: self(),
          nothing: nil,
          tuple: {1, 2}
        )

      assert IO.iodata_to_binary(iodata) |> String.ends_with?("\n")
      json = decode(iodata)

      assert json["level"] == "info"
      assert json["message"] == "[Mail] sent 2 items"
      assert json["feature"] == "Mail"
      assert json["zone_id"] == 3
      assert json["instance_id"] == 1
      assert json["character_id"] == 42
      assert json["char"] == "Tester"
      assert json["function"] == "BezgelorWorld.Mail.send/3"
      assert json["module"] == "BezgelorWorld.Mail"
      assert json["pid"] =~ "#PID<"
      assert json["tuple"] == "{1, 2}"
      assert json["nothing"] == nil
      assert json["time"] == "2025-10-11T07:04:44.767123Z"
      refute Map.has_key?(json, "gl")
    end

    test "a message without a tag has no feature; the wall-clock fallback has milliseconds" do
      json = decode(JSON.format(:error, "plain", @ts, []))
      refute Map.has_key?(json, "feature")
      assert json["time"] == "2026-10-11T07:04:44.767"
    end

    test "chardata and invalid binaries do not break a line" do
      json = decode(JSON.format(:info, ["a", ["b"]], @ts, bad: <<255, 254>>))
      assert json["message"] == "ab"
      assert is_binary(json["bad"])
    end
  end
end
