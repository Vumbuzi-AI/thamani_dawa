// JDK 17 or newer.
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;

public class ResolveStock {
    public static void main(String[] args) throws Exception {
        String body = """
            {
              "scan": "(00)061600000000000050",
              "site_gln": "0614141000012"
            }
            """;
        HttpRequest request = HttpRequest.newBuilder()
            .uri(URI.create("https://api.thamanidawa.com/partner/v1/stock/resolve"))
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
