// JDK 17 or newer.
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.UUID;

public class PackLogisticUnit {
    public static void main(String[] args) throws Exception {
        String body = """
            {
              "destination_gln": "0614141000029",
              "external_unit_id": "SHIPPER-001",
              "kind": "shipper",
              "serial_batch_id": "c2f4a1d0-6b1e-4a53-8f9a-1d2e3c4b5a69",
              "serials": [
                "000001",
                "000002"
              ],
              "ship_from_gln": "0614141000012"
            }
            """;
        // Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
        HttpRequest request = HttpRequest.newBuilder()
            .uri(URI.create("https://api.thamanidawa.com/partner/v1/logistic-units"))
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
