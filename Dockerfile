# Stage 1: Build our application using the .NET 10 SDK.
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build

WORKDIR /src

# Copy the project file and restore dependencies.
COPY *.csproj ./
RUN dotnet restore

# Copy the remaining source code and publish the application.
COPY . ./
RUN dotnet publish -c Release -o /app/publish --no-restore

# Stage 2: Use the smaller ASP.NET Core runtime image.
FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS runtime

WORKDIR /app

# Copy only the published application.
COPY --from=build /app/publish .

# Listen on port 8080 and run without root privileges.
ENV ASPNETCORE_HTTP_PORTS=8080
USER $APP_UID

EXPOSE 8080

ENTRYPOINT ["dotnet", "Homelab.Api.dll"]
