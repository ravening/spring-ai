FROM eclipse-temurin:21-jre AS runtime
WORKDIR /app
COPY target/bank-agent-azure-0.0.1-SNAPSHOT.jar app.jar
EXPOSE 8195 8196
ENTRYPOINT ["java", "-jar", "app.jar"]
