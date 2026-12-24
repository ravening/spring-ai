package com.example.bankazure.proactive;

import java.time.Clock;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

@Configuration
public class ProactiveTimeConfig {

    @Bean
    Clock proactiveClock() {
        return Clock.systemUTC();
    }
}
