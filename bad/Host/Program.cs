var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();

app.MapGet("/", () => $"Hello from Host ({Lib.WebApplicationBuilderExtensions.RegisteredServices})");

app.Run();
