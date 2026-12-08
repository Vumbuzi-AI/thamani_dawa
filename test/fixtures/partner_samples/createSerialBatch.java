// JDK 17 or newer.
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.UUID;

public class CreateSerialBatch {
    public static void main(String[] args) throws Exception {
        String body = """
            {
              "expiry_date": "2028-11-30",
              "external_batch_id": "LOT-2026-114",
              "gtin": "00012345600012",
              "lot": "L114",
              "production_date": "2026-12-01",
              "quantity": 5000,
              "ship_from_gln": "0614141000012"
            }
            """;
        // Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
        HttpRequest request = HttpRequest.newBuilder()
            .uri(URI.create("https://api.thamanidawa.com/partner/v1/serial-batches"))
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
