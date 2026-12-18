defmodule ThamaniDawa.GS1.MemberApiTest do
  use ExUnit.Case, async: false

  alias ThamaniDawa.GS1.MemberApi

  test "reads the minted SSCC from the member API body" do
    body = %{"sscc" => %{"result" => "success", "sscc" => "061600000000000019"}}

    assert {:ok, "061600000000000019"} = MemberApi.decode_create_response({:ok, 200, body})
  end

  test "classifies member API errors" do
    assert {:error, :not_found} =
             MemberApi.decode_contents_response({:ok, 404, %{"result" => "code does not exist!"}})

    assert {:error, :unavailable} = MemberApi.decode_contents_response({:error, :timeout})
    assert {:error, :unconfigured} = MemberApi.decode_create_response({:error, :unconfigured})

    assert {:error, {:invalid, "Missing required parameters. Please provide batch_info."}} =
             MemberApi.decode_create_response(
               {:ok, 400,
                %{"result" => "Missing required parameters. Please provide batch_info."}}
             )

    assert {:ok, %{"sscc" => "061600000000000019", "products" => []}} =
             MemberApi.decode_contents_response(
               {:ok, 200, %{"sscc" => "061600000000000019", "products" => []}}
             )
  end

  test "search_glns reads the directory list from data, list_glns from glns" do
    rows = [
      %{
        "gln" => "6162006101014",
        "company" => "KEMSA (KENYA MEDICAL SUPPLIES AUTHORITY)",
        "company_name" => "KEMSA (KENYA MEDICAL SUPPLIES AUTHORITY)",
        "address" => "Kisumu, Kenya"
      }
    ]

    assert {:ok, ^rows} = MemberApi.decode_glns_response({:ok, 200, %{"data" => rows}})

    assert {:ok, ^rows} =
             MemberApi.decode_glns_response({:ok, 200, %{"glns" => rows, "total" => 1}})
  end

  @stub_name :thamani_dawa_member_api_test

  test "GCP lookup rejects mismatched or contradictory responses and separates provider failures" do
    body = %{
      "result" => "success",
      "gcp" => "6164005409",
      "verification_status" => "verified",
      "valid" => true,
      "glns" => [],
      "glns_complete" => true
    }

    assert {:error, :multiple_owners} =
             MemberApi.decode_gcp_response(
               {:ok, 409, %{"result" => "This prefix has multiple local owners."}},
               "61620061"
             )

    assert {:ok, ^body} = MemberApi.decode_gcp_response({:ok, 200, body}, "6164005409")

    assert {:error, :unavailable} =
             MemberApi.decode_gcp_response({:ok, 200, body}, "6164005408")

    for malformed <- [Map.put(body, "valid", false), Map.put(body, "glns", ["bad"]), %{}] do
      assert {:error, :unavailable} =
               MemberApi.decode_gcp_response({:ok, 200, malformed}, "6164005409")
    end

    for {status, reason} <- [
          {401, :unauthorized},
          {403, :forbidden},
          {502, :registry_unauthorized},
          {503, :unavailable}
        ] do
      assert {:error, ^reason} = MemberApi.decode_gcp_response({:ok, status, %{}}, "6164005409")
    end
  end

  @token "test-api-token"
  # Deliberately padded and trailing-slashed: the client must normalize it
  # before building URLs, and drop the path for the /HBS/products sibling.
  @base_url " https://gs1.example.test/activate/ "

  setup_all do
    previous = Application.fetch_env(:thamani_dawa, MemberApi)

    Application.put_env(:thamani_dawa, MemberApi,
      base_url: @base_url,
      client: MemberApi,
      plug: {Req.Test, @stub_name}
    )

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:thamani_dawa, MemberApi, value)
        :error -> Application.delete_env(:thamani_dawa, MemberApi)
      end
    end)

    :ok
  end

  describe "serialisation_balance/1" do
    test "registers an exact contract origin using the organization's bearer token" do
      params = %{
        "gcp" => "8901234",
        "gln" => "8901234000007",
        "description" => "Mumbai",
        "address" => "India"
      }

      stub_post("/activate/register_contract_location", params, 200, %{
        "result" => "success",
        "contract_location" => Map.put(params, "active", true)
      })

      assert {:ok, %{"gln" => "8901234000007", "active" => true}} =
               MemberApi.register_contract_location(params, api_token: @token)
    end

    test "contract manufacturer discovery uses the GCP directory and filters exact prefixes" do
      stub_post(
        "/activate/lookup_gcp",
        %{"gcp" => "8901234"},
        200,
        %{
          "result" => "success",
          "gcp" => "8901234",
          "verification_status" => "verified",
          "valid" => true,
          "glns_complete" => true,
          "glns" => [
            %{"gln" => "8901234000007", "description" => "Mumbai"},
            %{"gln" => "0614141000784", "address" => "8901234 road"}
          ]
        }
      )

      assert {:ok, [%{"gln" => "8901234000007"}]} =
               MemberApi.glns_for_prefix("8901234", api_token: @token)
    end

    test "reads the balance" do
      stub_post("/activate/get_serialisation_balance", %{}, 200, %{
        "result" => "success",
        "balance" => %{
          "plan" => "flex",
          "status" => "overdue",
          "generated" => 12,
          "available" => 5,
          "next_billing_date" => "2026-11-30"
        }
      })

      assert {:ok,
              %{
                plan: "flex",
                status: "overdue",
                generated: 12,
                available: 5,
                next_billing_date: ~D[2026-11-30]
              }} = MemberApi.serialisation_balance(api_token: @token)
    end

    test "reports a missing key, a refusal, and an unexpected body" do
      assert MemberApi.serialisation_balance(api_token: nil) == {:error, :unconfigured}

      assert MemberApi.decode_balance_response({:ok, 401, %{}}) == {:error, :unauthorized}
      assert MemberApi.decode_balance_response({:ok, 403, %{}}) == {:error, :forbidden}
      assert MemberApi.decode_balance_response({:ok, 404, %{}}) == {:error, :unavailable}
      assert MemberApi.decode_balance_response({:ok, 200, %{}}) == {:error, :unavailable}
    end
  end

  describe "Data Upload" do
    test "posts existing identifiers without using generation endpoints" do
      stub_post("/activate/upload_gtins", %{"gtins" => ["06160000000000"]}, 201, %{
        "result" => "success",
        "created" => 1
      })

      assert {:ok, %{"created" => 1}} =
               MemberApi.upload_gtins(["06160000000000"], api_token: @token)

      params = %{
        "gtin" => "06160000000000",
        "batch" => "B1",
        "serials" => ["S-1"],
        "sscc" => "061600000000000019"
      }

      stub_post("/activate/upload_serials", params, 201, %{
        "result" => "success",
        "serials_added" => 1
      })

      assert {:ok, %{"serials_added" => 1}} =
               MemberApi.upload_serials(
                 "06160000000000",
                 "B1",
                 ["S-1"],
                 "061600000000000019",
                 api_token: @token
               )
    end

    test "preserves Data Upload validation details" do
      body = %{"result" => "No batches were added.", "errors" => ["Item 1 already exists"]}

      assert MemberApi.decode_data_upload_response({:ok, 422, body}) ==
               {:error, {:invalid, body}}
    end
  end

  describe "create_sscc/2" do
    test "posts the member body and reads a nested sscc" do
      params = %{
        "batch_info" => %{"batch" => "B1", "production" => "2026-01-01"},
        "address" => %{"city" => "Nairobi"}
      }

      stub_post("/activate/create_sscc", params, 201, %{
        "sscc" => %{"result" => "success", "sscc" => "061600000000000019"}
      })

      assert MemberApi.create_sscc(params, api_token: @token) == {:ok, "061600000000000019"}
    end

    test "accepts a flat sscc body" do
      stub_json(%{"sscc" => "061600000000000020"})

      assert MemberApi.create_sscc(%{}, api_token: @token) == {:ok, "061600000000000020"}
    end

    test "rejects a successful body without an sscc" do
      stub_json(%{"result" => "success"})

      assert MemberApi.create_sscc(%{}, api_token: @token) ==
               {:error, {:invalid, "GS1 did not return an SSCC"}}
    end

    test "maps documented API statuses" do
      cases = [
        {401, "no key", {:error, :unauthorized}},
        {403, "wrong account", {:error, :forbidden}},
        {400, "bad batch", {:error, {:invalid, "bad batch"}}},
        {402, "allocation exhausted", {:error, {:invalid, "allocation exhausted"}}},
        {404, "GLN not found", {:error, {:invalid, "GLN not found"}}},
        {422, "serials missing", {:error, {:invalid, "serials missing"}}},
        {500, "boom", {:error, :unavailable}}
      ]

      for {status, message, expected} <- cases do
        stub_json(status, %{"result" => message})
        assert MemberApi.create_sscc(%{}, api_token: @token) == expected
      end
    end

    test "400 without a result message gets the fallback message" do
      stub_json(400, %{"errors" => ["batch_info"]})

      assert MemberApi.create_sscc(%{}, api_token: @token) ==
               {:error, {:invalid, "GS1 rejected the SSCC request"}}
    end

    test "transport errors are unavailable and a missing token is unconfigured" do
      stub_transport_error(:timeout)
      assert MemberApi.create_sscc(%{}, api_token: @token) == {:error, :unavailable}

      assert MemberApi.create_sscc(%{}) == {:error, :unconfigured}
      assert MemberApi.create_sscc(%{}, api_token: "   ") == {:error, :unconfigured}
    end

    test "normalizes text and non-map response bodies before decoding" do
      stub_resp(fn conn -> Plug.Conn.send_resp(conn, 200, ~s({"sscc":"061600000000000019"})) end)
      assert MemberApi.create_sscc(%{}, api_token: @token) == {:ok, "061600000000000019"}

      stub_resp(fn conn -> Plug.Conn.send_resp(conn, 400, "bad batch info") end)

      assert MemberApi.create_sscc(%{}, api_token: @token) ==
               {:error, {:invalid, "bad batch info"}}

      stub_resp(fn conn -> Plug.Conn.send_resp(conn, 400, "[1,2]") end)
      assert MemberApi.create_sscc(%{}, api_token: @token) == {:error, {:invalid, "[1,2]"}}

      stub_resp(fn conn -> Req.Test.json(%{conn | status: 400}, ["unexpected"]) end)

      assert MemberApi.create_sscc(%{}, api_token: @token) ==
               {:error, {:invalid, ~s(["unexpected"])}}
    end
  end

  describe "shipper and pallet SSCCs" do
    test "create_shipper_sscc posts to its own endpoint" do
      params = %{"serials" => ["061414100000000001"]}

      stub_post("/activate/create_shipper_sscc", params, 200, %{"sscc" => "061600000000000021"})

      assert MemberApi.create_shipper_sscc(params, api_token: @token) ==
               {:ok, "061600000000000021"}
    end

    test "create_pallet_sscc posts the shipper list to its own endpoint" do
      params = %{"ssccs" => ["061600000000000021", "061600000000000022"]}

      stub_post("/activate/create_pallet_sscc", params, 200, %{"sscc" => "061600000000000023"})

      assert MemberApi.create_pallet_sscc(params, api_token: @token) ==
               {:ok, "061600000000000023"}
    end

    test "SSCC creation errors share the create decoder" do
      stub_json(422, %{"result" => "already on a pallet"})

      assert MemberApi.create_pallet_sscc(%{}, api_token: @token) ==
               {:error, {:invalid, "already on a pallet"}}
    end

    test "unpack_shipper_sscc posts serials and returns the new shipper body" do
      params = %{"sscc" => "261661661661636004", "serials" => ["serial-A"]}

      body = %{
        "sscc" => "261661661661637018",
        "source_sscc" => "261661661661636004",
        "source_remaining_count" => 22,
        "primary_serials" => ["serial-A"]
      }

      stub_post("/activate/unpack_shipper_sscc", params, 201, body)

      assert MemberApi.unpack_shipper_sscc(params, api_token: @token) == {:ok, body}
    end

    test "unpack_shipper_sscc maps missing-shipper and auth failures" do
      stub_json(404, %{"result" => "Shipper SSCC was not found on your account."})

      assert MemberApi.unpack_shipper_sscc(%{"sscc" => "x"}, api_token: @token) ==
               {:error, {:invalid, "Shipper SSCC was not found on your account."}}

      stub_json(401, %{})

      assert MemberApi.unpack_shipper_sscc(%{"sscc" => "x"}, api_token: @token) ==
               {:error, :unauthorized}
    end
  end

  describe "create_pallet_sscc/2 adopting an existing pallet" do
    test "returns the GS1 pallet that already holds exactly these shippers" do
      ssccs = ["061600000000000021", "061600000000000022"]

      stub_resp(fn conn ->
        case conn.request_path do
          "/activate/create_pallet_sscc" ->
            conn
            |> Plug.Conn.put_status(422)
            |> Req.Test.json(%{
              "result" => "These shipper SSCCs are already on a pallet: #{Enum.join(ssccs, ", ")}"
            })

          "/activate/list_pallet_ssccs" ->
            Req.Test.json(conn, %{
              "total_pages" => 1,
              "pallets" => [
                %{"sscc" => "061600000000000099", "shipper_ssccs" => ["061600000000000021"]},
                %{"sscc" => "061600000000000030", "shipper_ssccs" => Enum.reverse(ssccs)}
              ]
            })
        end
      end)

      assert MemberApi.create_pallet_sscc(%{"ssccs" => ssccs}, api_token: @token) ==
               {:ok, "061600000000000030"}
    end

    test "keeps the GS1 error when no pallet holds exactly these shippers" do
      message = "These shipper SSCCs are already on a pallet: 061600000000000021"

      stub_resp(fn conn ->
        case conn.request_path do
          "/activate/create_pallet_sscc" ->
            conn |> Plug.Conn.put_status(422) |> Req.Test.json(%{"result" => message})

          "/activate/list_pallet_ssccs" ->
            Req.Test.json(conn, %{
              "total_pages" => 1,
              "pallets" => [
                %{
                  "sscc" => "061600000000000099",
                  "shipper_ssccs" => ["061600000000000021", "061600000000000055"]
                }
              ]
            })
        end
      end)

      assert MemberApi.create_pallet_sscc(%{"ssccs" => ["061600000000000021"]}, api_token: @token) ==
               {:error, {:invalid, message}}
    end
  end

  describe "sscc_contents/2" do
    test "returns the API body on success" do
      body = %{"sscc" => "061600000000000019", "products" => [%{"gtin" => "614141000012"}]}

      stub_post("/activate/get_sscc_contents", %{"sscc" => "061600000000000019"}, 200, body)

      assert MemberApi.sscc_contents("061600000000000019", api_token: @token) == {:ok, body}
    end

    test "maps 404, auth, server, transport and missing-token outcomes" do
      for {status, expected} <- [
            {404, {:error, :not_found}},
            {401, {:error, :unauthorized}},
            {403, {:error, :forbidden}},
            {503, {:error, :unavailable}}
          ] do
        stub_json(status, %{"result" => "no such code"})
        assert MemberApi.sscc_contents("x", api_token: @token) == expected
      end

      stub_transport_error(:econnrefused)
      assert MemberApi.sscc_contents("x", api_token: @token) == {:error, :unavailable}
      assert MemberApi.sscc_contents("x") == {:error, :unconfigured}
    end
  end

  describe "create_serials/2" do
    test "posts the serialisation body and returns the API body" do
      params = %{
        "barcode" => "614141000012",
        "batch" => "B1",
        "production" => "2026-01-01",
        "expiry" => "2028-01-01",
        "trade_item_qty" => 10,
        "shipper_qty" => 2,
        "from" => 1,
        "to" => 20
      }

      stub_post("/activate/create_serialised_datamatrix", params, 200, %{
        "serials" => [%{"serial" => "00000000000001"}]
      })

      assert MemberApi.create_serials(params, api_token: @token) ==
               {:ok, %{"serials" => [%{"serial" => "00000000000001"}]}}
    end

    test "maps API, transport and missing-token failures" do
      for {status, body, expected} <- [
            {404, %{}, {:error, :not_found}},
            {401, %{}, {:error, :unauthorized}},
            {403, %{}, {:error, :forbidden}},
            {400, %{"result" => "bad batch"}, {:error, {:invalid, "bad batch"}}},
            {400, %{}, {:error, {:invalid, "GS1 rejected the serialisation request"}}},
            {422, %{"result" => "serials missing"}, {:error, :unavailable}}
          ] do
        stub_json(status, body)
        assert MemberApi.create_serials(%{}, api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.create_serials(%{}, api_token: @token) == {:error, :unavailable}
      assert MemberApi.create_serials(%{}) == {:error, :unconfigured}
    end

    test "preserves a supplied Idempotency-Key and derives one otherwise" do
      test_pid = self()

      Req.Test.stub(@stub_name, fn conn ->
        send(test_pid, {:idempotency_key, Plug.Conn.get_req_header(conn, "idempotency-key")})
        Req.Test.json(conn, %{"result" => "success"})
      end)

      assert {:ok, _} = MemberApi.create_serials(%{}, api_token: @token, idempotency_key: "run-1")
      assert_received {:idempotency_key, ["run-1"]}

      assert {:ok, _} = MemberApi.create_serials(%{}, api_token: @token)
      assert_received {:idempotency_key, [derived_key]}
      assert derived_key == MemberApi.idempotency_key("serials", %{})
    end

    test "retries creates with derived and supplied idempotency keys" do
      test_pid = self()

      Req.Test.stub(@stub_name, fn conn ->
        send(test_pid, :attempt)
        Req.Test.transport_error(conn, :timeout)
      end)

      assert {:error, :unavailable} =
               MemberApi.create_serials(%{}, api_token: @token, retry_delay: 0, max_retries: 2)

      for _ <- 1..3, do: assert_received(:attempt)
      refute_received :attempt

      assert {:error, :unavailable} =
               MemberApi.create_serials(%{},
                 api_token: @token,
                 idempotency_key: "run-2",
                 retry_delay: 0,
                 max_retries: 2
               )

      for _ <- 1..3, do: assert_received(:attempt)
      refute_received :attempt
    end
  end

  describe "list_products/2" do
    test "gets products from the origin host and normalizes them" do
      stub_get("/HBS/products", 200, %{
        "products" => [
          %{
            "gtin" => "614141000012",
            "name" => "Paracetamol",
            "description" => "500mg",
            "status" => "true",
            "serial_count" => 10,
            "sscc_count" => 2
          },
          %{"gtin" => "614141000013", "name" => "Aspirin", "status" => "false"}
        ]
      })

      assert MemberApi.list_products(%{page: 2}, api_token: @token) ==
               {:ok,
                [
                  %{
                    "gtin" => "614141000012",
                    "name" => "Paracetamol",
                    "brand_owner" => nil,
                    "description" => "500mg",
                    "status" => "active",
                    "serial_count" => 10,
                    "sscc_count" => 2
                  },
                  %{
                    "gtin" => "614141000013",
                    "name" => "Aspirin",
                    "brand_owner" => nil,
                    "description" => nil,
                    "status" => "inactive",
                    "serial_count" => nil,
                    "sscc_count" => nil
                  }
                ]}
    end

    test "a 200 without a products list is an empty list" do
      stub_json(%{"something_else" => true})
      assert MemberApi.list_products(%{}, api_token: @token) == {:ok, []}
    end

    test "maps auth, server, transport and missing-token failures" do
      for {status, expected} <- [
            {401, {:error, :unauthorized}},
            {403, {:error, :forbidden}},
            {500, {:error, :unavailable}}
          ] do
        stub_json(status, %{"result" => "nope"})
        assert MemberApi.list_products(%{}, api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.list_products(%{}, api_token: @token) == {:error, :unavailable}
      assert MemberApi.list_products(%{}) == {:error, :unconfigured}
    end
  end

  describe "get_company_prefixes/1" do
    test "posts an empty body and reads company prefixes" do
      stub_post("/activate/get_company_prefixes", %{}, 200, %{
        "company_prefixes" => ["6160001", "6160002"]
      })

      assert MemberApi.get_company_prefixes(api_token: @token) == {:ok, ["6160001", "6160002"]}
    end

    test "a 200 without prefixes is an empty list" do
      stub_json(%{"result" => "ok"})
      assert MemberApi.get_company_prefixes(api_token: @token) == {:ok, []}
    end

    test "maps auth and generic failures, including a missing token" do
      for {status, expected} <- [
            {401, {:error, :unauthorized}},
            {403, {:error, :forbidden}},
            {500, {:error, :unavailable}}
          ] do
        stub_json(status, %{"result" => "nope"})
        assert MemberApi.get_company_prefixes(api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.get_company_prefixes(api_token: @token) == {:error, :unavailable}
      assert MemberApi.get_company_prefixes() == {:error, :unavailable}
    end
  end

  describe "list_glns/1 and search_glns/2" do
    test "list_glns posts default paging and normalizes rows" do
      stub_post("/activate/list_glns", %{"per_page" => 500, "page" => 1}, 200, %{
        "glns" => [
          %{"gln" => "0614141000784", "company_name" => "Test Licensee"},
          %{"gln" => "0614141000456", "company" => "Explicit Company"},
          "not-a-row"
        ]
      })

      assert MemberApi.list_glns(api_token: @token) ==
               {:ok,
                [
                  %{
                    "gln" => "0614141000784",
                    "company_name" => "Test Licensee",
                    "company" => "Test Licensee"
                  },
                  %{"gln" => "0614141000456", "company" => "Explicit Company"},
                  "not-a-row"
                ]}
    end

    test "search_glns posts the query with default paging and reads data rows" do
      stub_post(
        "/activate/search_glns",
        %{"query" => "KEMSA", "per_page" => 25, "page" => 1},
        200,
        %{"data" => [%{"gln" => "6162006101014", "company_name" => "KEMSA"}]}
      )

      assert MemberApi.search_glns("KEMSA", api_token: @token) ==
               {:ok,
                [%{"gln" => "6162006101014", "company_name" => "KEMSA", "company" => "KEMSA"}]}
    end

    test "malformed 200 bodies and failures are unavailable" do
      stub_json(%{"unexpected" => []})
      assert MemberApi.list_glns(api_token: @token) == {:error, :unavailable}

      for {status, expected} <- [
            {401, {:error, :unauthorized}},
            {403, {:error, :forbidden}},
            {404, {:error, :unavailable}},
            {500, {:error, :unavailable}}
          ] do
        stub_json(status, %{"result" => "nope"})
        assert MemberApi.list_glns(api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.list_glns(api_token: @token) == {:error, :unavailable}
      assert MemberApi.list_glns() == {:error, :unavailable}
    end
  end

  describe "barcode_batches/2" do
    test "posts the GTIN and reads batches, dropping malformed rows" do
      stub_post("/activate/getbarcode_batches", %{"barcode" => "614141000012"}, 200, %{
        "product" => %{
          "batches" => [
            %{"batch" => "B1", "serial_count" => 10},
            "not-a-batch"
          ]
        }
      })

      assert MemberApi.barcode_batches("614141000012", api_token: @token) ==
               {:ok, [%{"batch" => "B1", "serial_count" => 10}]}
    end

    test "404 and a 200 without batches mean no batches" do
      stub_json(404, %{"result" => "not found"})
      assert MemberApi.barcode_batches("x", api_token: @token) == {:ok, []}

      stub_json(%{"result" => "ok"})
      assert MemberApi.barcode_batches("x", api_token: @token) == {:ok, []}
    end

    test "maps auth, validation, server, transport and missing-token failures" do
      for {status, expected} <- [
            {401, {:error, :unauthorized}},
            {403, {:error, :forbidden}},
            {400, {:error, :unavailable}},
            {500, {:error, :unavailable}}
          ] do
        stub_json(status, %{"result" => "nope"})
        assert MemberApi.barcode_batches("x", api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.barcode_batches("x", api_token: @token) == {:error, :unavailable}
      assert MemberApi.barcode_batches("x") == {:error, :unconfigured}
    end
  end

  describe "batch_serials/3" do
    test "posts the GTIN and batch and filters malformed results" do
      stub_post(
        "/activate/get_batch_serials",
        %{"barcode" => "614141000012", "batch" => "B1"},
        200,
        %{"results" => [%{"serial" => "00000000000001"}, "not-a-serial"]}
      )

      assert MemberApi.batch_serials("614141000012", "B1", api_token: @token) ==
               {:ok, [%{"serial" => "00000000000001"}]}
    end

    test "404 and a 200 without results mean no serials" do
      stub_json(404, %{"result" => "not found"})
      assert MemberApi.batch_serials("x", "B1", api_token: @token) == {:ok, []}

      stub_json(%{"result" => "ok"})
      assert MemberApi.batch_serials("x", "B1", api_token: @token) == {:ok, []}
    end

    test "maps API, transport and missing-token failures" do
      for {status, body, expected} <- [
            {401, %{}, {:error, :unauthorized}},
            {403, %{}, {:error, :forbidden}},
            {400, %{"result" => "bad batch"}, {:error, {:invalid, "bad batch"}}},
            {422, %{"result" => "busy"}, {:error, :unavailable}}
          ] do
        stub_json(status, body)
        assert MemberApi.batch_serials("x", "B1", api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.batch_serials("x", "B1", api_token: @token) == {:error, :unavailable}
      assert MemberApi.batch_serials("x", "B1") == {:error, :unconfigured}
    end
  end

  describe "batch_serial_page/4" do
    test "merges the paging query with GTIN and batch and returns metadata" do
      query = %{
        "page" => 2,
        "per_page" => 10,
        "search" => "ABC",
        "exclude_serials" => ["00000000000001"]
      }

      stub_post(
        "/activate/get_batch_serials",
        Map.merge(query, %{"barcode" => "614141000012", "batch" => "B1"}),
        200,
        %{
          "results" => [%{"serial" => "00000000000002"}, "not-a-serial"],
          "page" => 2,
          "per_page" => 10,
          "total" => 42,
          "total_pages" => 5
        }
      )

      assert MemberApi.batch_serial_page("614141000012", "B1", query, api_token: @token) ==
               {:ok,
                %{
                  results: [%{"serial" => "00000000000002"}],
                  page: 2,
                  per_page: 10,
                  total: 42,
                  total_pages: 5
                }}
    end

    test "defaults missing pagination fields from the result size" do
      stub_json(%{"results" => [%{"serial" => "a"}, %{"serial" => "b"}]})

      assert MemberApi.batch_serial_page("x", "B1", %{}, api_token: @token) ==
               {:ok,
                %{
                  results: [%{"serial" => "a"}, %{"serial" => "b"}],
                  page: 1,
                  per_page: 2,
                  total: 2,
                  total_pages: 1
                }}
    end

    test "404 is an empty page" do
      stub_json(404, %{"result" => "not found"})

      assert MemberApi.batch_serial_page("x", "B1", %{}, api_token: @token) ==
               {:ok, %{results: [], page: 1, per_page: 0, total: 0, total_pages: 1}}
    end

    test "maps auth and validation errors through the serial decoder" do
      for {status, body, expected} <- [
            {401, %{}, {:error, :unauthorized}},
            {403, %{}, {:error, :forbidden}},
            {400, %{"result" => "bad page"}, {:error, {:invalid, "bad page"}}},
            {422, %{"result" => "busy"},
             {:error, {:unavailable, ~s(HTTP 422: %{"result" => "busy"})}}}
          ] do
        stub_json(status, body)
        assert MemberApi.batch_serial_page("x", "B1", %{}, api_token: @token) == expected
      end
    end

    test "describes unexpected HTTP answers and network failures" do
      stub_json(500, %{"result" => "boom"})

      assert {:error, {:unavailable, message}} =
               MemberApi.batch_serial_page("x", "B1", %{}, api_token: @token)

      assert message =~ "HTTP 500"

      stub_transport_error(:timeout)

      assert {:error, {:unavailable, message}} =
               MemberApi.batch_serial_page("x", "B1", %{}, api_token: @token)

      assert message =~ "timeout"

      assert MemberApi.batch_serial_page("x", "B1", %{}) == {:error, :unconfigured}
    end
  end

  describe "unpacked_serials/3" do
    test "posts the GTIN with a batch and filters malformed serials" do
      stub_post(
        "/activate/list_unpacked_serials",
        %{"barcode" => "614141000012", "limit" => 1000, "batch" => "B1"},
        200,
        %{"serials" => [%{"serial" => "00000000000001"}, "not-a-serial"]}
      )

      assert MemberApi.unpacked_serials("614141000012", "B1", api_token: @token) ==
               {:ok, [%{"serial" => "00000000000001"}]}
    end

    test "nil and blank batches are omitted from the request" do
      stub_post(
        "/activate/list_unpacked_serials",
        %{"barcode" => "614141000012", "limit" => 1000},
        200,
        %{"serials" => []}
      )

      assert MemberApi.unpacked_serials("614141000012", nil, api_token: @token) == {:ok, []}
      assert MemberApi.unpacked_serials("614141000012", "", api_token: @token) == {:ok, []}
    end

    test "a 200 without serials is an empty list" do
      stub_json(%{"result" => "ok"})
      assert MemberApi.unpacked_serials("x", nil, api_token: @token) == {:ok, []}
    end

    test "maps API, transport and missing-token failures" do
      for {status, expected} <- [
            {401, {:error, :unauthorized}},
            {403, {:error, :forbidden}},
            {400, {:error, {:invalid, "bad batch"}}},
            {500, {:error, :unavailable}}
          ] do
        stub_json(status, %{"result" => "bad batch"})
        assert MemberApi.unpacked_serials("x", nil, api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.unpacked_serials("x", nil, api_token: @token) == {:error, :unavailable}
      assert MemberApi.unpacked_serials("x", nil) == {:error, :unconfigured}
    end
  end

  describe "mobile users" do
    test "list_mobile_users wraps the API list" do
      users = [%{"id" => "u1", "name" => "Ana", "active" => true}]

      stub_post("/activate/list_healthcare_mobile_users", %{}, 200, %{"mobile_users" => users})

      assert MemberApi.list_mobile_users(api_token: @token) == {:ok, users}
    end

    test "list_mobile_users tolerates a missing list" do
      stub_json(%{"result" => "ok"})
      assert MemberApi.list_mobile_users(api_token: @token) == {:ok, []}
    end

    test "create_mobile_user posts the supplied params" do
      params = %{"name" => "Ana", "username" => "ana", "role" => "distribution"}

      stub_post("/activate/create_healthcare_mobile_user", params, 201, %{
        "result" => "created"
      })

      assert MemberApi.create_mobile_user(params, api_token: @token) ==
               {:ok, %{"result" => "created"}}
    end

    test "update_mobile_user adds the id to the params" do
      params = %{"name" => "Ana"}

      stub_post("/activate/update_healthcare_mobile_user", Map.put(params, "id", "u1"), 200, %{
        "result" => "updated"
      })

      assert MemberApi.update_mobile_user("u1", params, api_token: @token) ==
               {:ok, %{"result" => "updated"}}
    end

    test "resend_mobile_user_pin posts the id" do
      stub_post("/activate/resend_healthcare_mobile_user_pin", %{"id" => "u1"}, 200, %{
        "result" => "sent"
      })

      assert MemberApi.resend_mobile_user_pin("u1", api_token: @token) ==
               {:ok, %{"result" => "sent"}}
    end

    test "set_mobile_user_active posts the id and active flag" do
      stub_post(
        "/activate/set_healthcare_mobile_user_active",
        %{"id" => "u1", "active" => false},
        200,
        %{
          "result" => "updated"
        }
      )

      assert MemberApi.set_mobile_user_active("u1", false, api_token: @token) ==
               {:ok, %{"result" => "updated"}}
    end

    test "classifies mobile user API errors" do
      cases = [
        {422, %{"errors" => %{"email" => ["taken"]}},
         {:error, {:validation, %{"email" => ["taken"]}}}},
        {404, %{"result" => "missing"}, {:error, :not_found}},
        {403, %{"result" => "not a healthcare account"},
         {:error, {:invalid, "not a healthcare account"}}},
        {401, %{"result" => "bad key"}, {:error, :unauthorized}},
        {403, %{}, {:error, :unauthorized}},
        {400, %{"result" => "bad email"}, {:error, {:invalid, "bad email"}}},
        {500, %{"result" => "boom"}, {:error, :unavailable}}
      ]

      for {status, body, expected} <- cases do
        stub_json(status, body)
        assert MemberApi.list_mobile_users(api_token: @token) == expected
      end

      stub_transport_error(:timeout)
      assert MemberApi.list_mobile_users(api_token: @token) == {:error, :unavailable}
      assert MemberApi.list_mobile_users() == {:error, :unconfigured}
    end
  end

  test "company profile preserves the GS1 sector while prefix callers retain their list contract" do
    profile = %{
      "result" => "success",
      "company_prefixes" => ["6160001"],
      "member_id" => "123",
      "company" => "Healthcare Member",
      "sector" => "Healthcare Distributor"
    }

    stub_json(profile)
    assert {:ok, ^profile} = MemberApi.get_company_profile(api_token: @token)
    assert {:ok, ["6160001"]} = MemberApi.get_company_prefixes(api_token: @token)
  end

  defp stub_json(body), do: stub_json(200, body)

  defp stub_json(status, body) do
    stub_resp(fn conn ->
      conn
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(body)
    end)
  end

  defp stub_transport_error(reason) do
    stub_resp(fn conn -> Req.Test.transport_error(conn, reason) end)
  end

  defp stub_resp(fun), do: Req.Test.stub(@stub_name, fun)

  defp stub_post(path, expected_body, status, response) do
    stub_resp(fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == path
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer " <> @token]
      assert conn.body_params == expected_body

      conn
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(response)
    end)
  end

  defp stub_get(path, status, response) do
    stub_resp(fn conn ->
      assert conn.method == "GET"
      assert conn.request_path == path
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer " <> @token]

      conn
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(response)
    end)
  end
end
