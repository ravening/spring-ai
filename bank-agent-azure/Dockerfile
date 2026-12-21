# ---- Build stage ----
FROM eclipse-temurin:21-jdk AS build
WORKDIR /app

# Copy pom first for dependency caching
COPY pom.xml .
RUN mvn -q -B dependency:go-offline

# Copy source and build both JARs
COPY src ./src

# Build the main app JAR (default profile)
RUN mvn -q -B -DskipTests package \
    && cp target/bank-agent-azure-*.jar target/app.jar

# Build the MCP server JAR (mcp-server profile changes the main class)
RUN mvn -q -B -DskipTests -Pmcp-server package \
    && cp target/bank-agent-azure-*.jar target/mcp.jar

# ---- App runtime stage ----
FROM eclipse-temurin:21-jre AS app
WORKDIR /app
RUN groupadd -r appgroup && useradd -r -g appgroup appuser \
    && mkdir -p data && chown -R appuser:appgroup /app
COPY --from=build /app/target/app.jar app.jar
USER appuser
EXPOSE 8195
ENTRYPOINT ["java", "-jar", "app.jar"]

# ---- MCP server runtime stage ----
FROM eclipse-temurin:21-jre AS mcp
WORKDIR /app
RUN groupadd -r appgroup && useradd -r -g appgroup appuser \
    && mkdir -p data && chown -R appuser:appgroup /app
COPY --from=build /app/target/mcp.jar app.jar
USER appuser
EXPOSE 8196
ENTRYPOINT ["java", "-jar", "app.jar"]
