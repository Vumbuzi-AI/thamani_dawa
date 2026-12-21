// JDK 17 or newer.
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.UUID;

public class CreateContractSite {
    public static void main(String[] args) throws Exception {
        String body = """
            {
              "address": "Namanga Road, Kitengela",
              "gln": "6161234000017",
              "name": "Kitengela plant"
            }
            """;
        // Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
        HttpRequest request = HttpRequest.newBuilder()
            .uri(URI.create("https://api.thamanidawa.com/partner/v1/contract-manufacturers/12/sites"))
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
