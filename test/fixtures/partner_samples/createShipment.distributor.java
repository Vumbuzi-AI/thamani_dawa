// JDK 17 or newer.
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.UUID;

public class CreateShipment {
    public static void main(String[] args) throws Exception {
        String body = """
            {
              "external_shipment_id": "SHIP-001",
              "parcels": [
                {
                  "external_parcel_id": "CASE-001",
                  "items": [
                    {
                      "gtin": "00012345600012",
                      "serial": "000042"
                    }
                  ]
                }
              ]
            }
            """;
        // Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
        HttpRequest request = HttpRequest.newBuilder()
            .uri(URI.create("https://api.thamanidawa.com/partner/v1/orders/7c9e6679-7425-40de-944b-e07fc1f90ae7/shipments"))
            .header("Authorization", "Bearer " + System.getenv("TD_API_KEY"))
            .header("Idempotency-Key", UUID.randomUUID().toString())
            .header("Content-Type", "application/json")
            .POST(HttpRequest.BodyPublishers.ofString(body))
            .build();

        HttpResponse<String> response =
            HttpClient.newHttpClient().send(request, HttpResponse.BodyHandlers.ofString());
        System.out.println(response.statusCode());
        System.out.println(response.body());
    }
}
