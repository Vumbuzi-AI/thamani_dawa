// JDK 17 or newer.
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;

public class CreateWebhook {
    public static void main(String[] args) throws Exception {
        String body = """
            {
              "event_types": [
                "job.completed",
                "job.failed",
                "shipment.dispatched",
                "shipment.cancelled",
                "event.confirmed",
                "event.rejected",
                "event.unknown"
              ],
              "url": "https://erp.example.com/hooks/thamani"
            }
            """;
        HttpRequest request = HttpRequest.newBuilder()
            .uri(URI.create("https://api.thamanidawa.com/partner/v1/webhooks"))
            .header("Authorization", "Bearer " + System.getenv("TD_API_KEY"))
            .header("Content-Type", "application/json")
            .POST(HttpRequest.BodyPublishers.ofString(body))
            .build();

        HttpResponse<String> response =
            HttpClient.newHttpClient().send(request, HttpResponse.BodyHandlers.ofString());
        System.out.println(response.statusCode());
        System.out.println(response.body());
    }
}
