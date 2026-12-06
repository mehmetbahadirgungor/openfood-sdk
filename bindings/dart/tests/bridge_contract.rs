#![cfg(not(target_arch = "wasm32"))]

use std::sync::{Arc, Mutex};

use flutter_rust_bridge::DartFnFuture;
use futures::{channel::oneshot, executor::block_on, join};
use openfood_dart_bridge::api::*;
use serde_json::{Value, json};

const SEARCH_CAPABILITY: &str = r#"{"text_search":true,"pagination":true}"#;

fn success(payload: Value) -> BridgeProviderResponse {
    BridgeProviderResponse {
        payload_json: Some(payload.to_string()),
        error: None,
    }
}

fn food(provider: &str, id: &str) -> Value {
    json!({
        "identity": {"provider_id": provider, "external_id": id, "gtin": "3017620422003"},
        "name": id,
        "brands": ["Example"],
        "provenance": {"retrieved_at": "2026-11-30T15:00:00+03:00"},
        "nutrition": {
            "sets": [{
                "amount": 100,
                "unit": "g",
                "basis": "standard_amount",
                "nutrients": {"protein": {"value": 0, "unit": "g"}}
            }]
        }
    })
}

fn decode(data: &BridgeDataResult) -> Value {
    serde_json::from_str(&data.json).unwrap()
}

fn route_all(
    request: BridgeProviderRequest,
    _token: BridgeCancellation,
) -> DartFnFuture<BridgeProviderResponse> {
    Box::pin(async move {
        let payload = match request.operation {
            BridgeProviderOperation::Search => {
                assert_eq!(request.query.as_deref(), Some("spread"));
                assert_eq!(request.page_size, Some(2));
                assert_eq!(
                    request.filters_json.as_deref(),
                    Some(r#"{"brand":"Example"}"#)
                );
                let options: Value = serde_json::from_str(&request.options_json).unwrap();
                assert_eq!(options["language"], "en");
                assert_eq!(options["fields"], json!(["nutrition"]));
                assert_eq!(options["nutrients"], json!(["protein"]));
                assert_eq!(options["include_raw_data"], false);
                match request.cursor.as_deref() {
                    None => {
                        json!({"foods": [food("fixture", "first")], "total_count": 2, "next_cursor": "page2"})
                    }
                    Some("page2") => {
                        json!({"foods": [food("fixture", "second")], "total_count": 2})
                    }
                    other => panic!("unexpected cursor {other:?}"),
                }
            }
            BridgeProviderOperation::Barcode => {
                assert_eq!(request.barcode.as_deref(), Some("03017620422003"));
                json!({"foods": [food("fixture", "first")]})
            }
            BridgeProviderOperation::Id => match request.external_ids[0].as_str() {
                "missing" => Value::Null,
                id => food("fixture", id),
            },
            BridgeProviderOperation::Batch => {
                assert_eq!(request.external_ids, ["first", "missing", "denied"]);
                json!([
                    {"external_id":"first", "outcome":{"status":"found", "food":food("fixture", "first")}},
                    {"external_id":"missing", "outcome":{"status":"not_found"}},
                    {"external_id":"denied", "outcome":{"status":"failed", "error":{"code":"authentication"}}}
                ])
            }
        };
        success(payload)
    })
}

#[test]
fn routes_queries_and_all_lookups_through_the_shared_models() {
    block_on(async {
        let client = bridge_client_create(None).unwrap();
        let token = bridge_cancellation_create();
        let capabilities = json!({
            "text_search": true, "barcode_lookup": true, "id_lookup": true,
            "batch_lookup": true, "pagination": true, "max_page_size": 2,
            "filters": {"brand": true}, "localization": {"language": true}
        });
        bridge_client_register_provider(
            &client,
            "fixture".into(),
            capabilities.to_string(),
            None,
            route_all,
        )
        .await
        .unwrap();
        let options = json!({
            "providers": ["fixture"], "page_size": 15, "deduplicate": false,
            "language": "en", "profile": "custom", "nutrients": ["protein"],
            "filters": {"brand": "Example"}, "include_raw_data": true,
        });
        let first = bridge_search(&client, "spread".into(), Some(options.to_string()), &token)
            .await
            .unwrap();
        let result = decode(&first.data);
        assert!(!first.data.is_partial);
        assert_eq!(result["total_count"], 2);
        assert_eq!(result["has_next_page"], true);
        assert_eq!(
            result["provider_results"][0]["outcome"]["status"],
            "success"
        );
        let primary = &result["items"][0]["primary"];
        assert_eq!(primary["identity"]["gtin"], "03017620422003");
        assert_eq!(
            primary["provenance"]["retrieved_at"],
            "2026-11-30T12:00:00Z"
        );
        assert!(primary.get("brands").is_none());
        assert_eq!(
            primary["nutrition"]["sets"][0]["nutrients"]["protein"]["value"],
            0.0
        );
        assert!(
            primary["nutrition"]["sets"][0]["nutrients"]
                .get("sugars")
                .is_none()
        );
        let second = bridge_next_page(&first.page, &token)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(
            decode(&second.data)["items"][0]["primary"]["name"],
            "second"
        );
        assert!(
            bridge_next_page(&second.page, &token)
                .await
                .unwrap()
                .is_none()
        );

        let barcode = bridge_get_by_barcode(&client, "3017620422003".into(), None, &token)
            .await
            .unwrap();
        assert_eq!(decode(&barcode)["items"][0]["primary"]["name"], "first");
        let invalid_barcode = bridge_get_by_barcode(&client, "3017620422000".into(), None, &token)
            .await
            .err()
            .unwrap();
        assert_eq!(invalid_barcode.code, BridgeErrorCode::InvalidRequest);

        let item = bridge_get_by_id(&client, "fixture".into(), "direct".into(), None, &token)
            .await
            .unwrap();
        assert_eq!(decode(&item)["items"][0]["primary"]["name"], "direct");
        let missing = bridge_get_by_id(&client, "fixture".into(), "missing".into(), None, &token)
            .await
            .unwrap();
        assert_eq!(decode(&missing)["items"], json!([]));
        assert_eq!(
            decode(&missing)["provider_results"][0]["outcome"]["status"],
            "success"
        );

        let batch = bridge_get_batch(
            &client,
            "fixture".into(),
            vec![
                "first".into(),
                "missing".into(),
                "first".into(),
                "denied".into(),
            ],
            None,
            &token,
        )
        .await
        .unwrap();
        assert!(batch.is_partial);
        let batch = decode(&batch);
        assert_eq!(batch["items"][0], batch["items"][2]);
        assert_eq!(batch["items"][1]["outcome"]["status"], "not_found");
        assert_eq!(
            batch["items"][3]["outcome"]["error"]["code"],
            "authentication"
        );
    });
}

#[test]
fn preserves_valid_outcomes_and_sanitizes_callback_failures() {
    block_on(async {
        let client = bridge_client_create(None).unwrap();
        let token = bridge_cancellation_create();
        for id in ["good", "bad", "invalid"] {
            bridge_client_register_provider(
                &client,
                id.into(),
                SEARCH_CAPABILITY.into(),
                None,
                move |_, _| {
                    Box::pin(async move {
                        match id {
                            "good" => success(json!({"foods": [food(id, "valid")]})),
                            "bad" => BridgeProviderResponse {
                                payload_json: None,
                                error: Some(BridgeError {
                                    code: BridgeErrorCode::Authentication,
                                    http_status: Some(401),
                                    retry_after_millis: None,
                                    invalid_request: Some(
                                        "secret which the decoder rejects".into(),
                                    ),
                                }),
                            },
                            _ => BridgeProviderResponse {
                                payload_json: Some("malformed-secret".into()),
                                error: None,
                            },
                        }
                    })
                },
            )
            .await
            .unwrap();
        }
        let result = bridge_search(&client, "query".into(), None, &token)
            .await
            .unwrap();
        assert!(result.data.is_partial);
        assert!(!result.data.json.contains("secret"));
        let data = decode(&result.data);
        assert_eq!(data["items"].as_array().unwrap().len(), 1);
        let errors: Vec<_> = data["provider_results"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|result| result["outcome"].get("error"))
            .collect();
        assert!(errors.contains(&&json!({"code":"authentication", "details":{"http_status":401}})));
        assert!(errors.contains(&&json!({"code":"parse", "details":{}})));

        let options = Some(r#"{"ranking":"custom"}"#.into());
        let error = bridge_search(&client, "query".into(), options, &token)
            .await
            .err()
            .unwrap();
        assert_eq!(error.code, BridgeErrorCode::InvalidRequest);
        assert_eq!(
            error.invalid_request.as_deref(),
            Some("missing_custom_ranker")
        );
    });
}

#[test]
fn retains_only_admitted_callbacks_and_keeps_registries_isolated() {
    block_on(async {
        let client = bridge_client_create(None).unwrap();
        let isolated = bridge_client_create(None).unwrap();
        assert_eq!(
            bridge_client_lifecycle(&client).await.unwrap(),
            BridgeLifecycle::Created
        );
        let (started_sender, started) = oneshot::channel();
        let (release, released) = oneshot::channel();
        let old_callback = Arc::new(());
        let retained = Arc::clone(&old_callback);
        let sync = Mutex::new(Some((started_sender, released)));
        bridge_client_register_provider(
            &client,
            "fixture".into(),
            SEARCH_CAPABILITY.into(),
            None,
            move |_, _| {
                let (started, released) = sync.lock().unwrap().take().expect("one old callback");
                let retained = Arc::clone(&retained);
                Box::pin(async move {
                    started.send(()).unwrap();
                    released.await.unwrap();
                    drop(retained);
                    success(json!({"foods":[food("fixture", "old")], "next_cursor":"old-cursor"}))
                })
            },
        )
        .await
        .unwrap();
        assert_eq!(
            bridge_client_lifecycle(&client).await.unwrap(),
            BridgeLifecycle::Active
        );
        assert!(bridge_client_providers(&isolated).await.unwrap().is_empty());
        bridge_client_set_provider_priority(&client, "fixture".into(), 7)
            .await
            .unwrap();
        bridge_client_disable_provider(&client, "fixture".into())
            .await
            .unwrap();
        let disabled = bridge_client_get_provider(&client, "fixture".into())
            .await
            .unwrap()
            .unwrap();
        assert!(!disabled.enabled);
        assert_eq!(disabled.priority, 7);
        bridge_client_enable_provider(&client, "fixture".into())
            .await
            .unwrap();
        let token = bridge_cancellation_create();
        let (old, ()) = join!(bridge_search(&client, "old".into(), None, &token), async {
            started.await.unwrap();
            bridge_client_remove_provider(&client, "fixture".into())
                .await
                .unwrap();
            assert!(
                bridge_client_get_provider(&client, "fixture".into())
                    .await
                    .unwrap()
                    .is_none()
            );
            assert!(Arc::strong_count(&old_callback) > 1);
            bridge_client_register_provider(
                &client,
                "fixture".into(),
                SEARCH_CAPABILITY.into(),
                None,
                |request, _| {
                    Box::pin(async move {
                        assert!(request.cursor.is_none());
                        success(json!({"foods": [food("fixture", "replacement")]}))
                    })
                },
            )
            .await
            .unwrap();
            let replacement = bridge_search(&client, "new".into(), None, &token)
                .await
                .unwrap();
            assert_eq!(
                decode(&replacement.data)["items"][0]["primary"]["name"],
                "replacement"
            );
            release.send(()).unwrap();
        });
        let old = old.unwrap();
        assert_eq!(decode(&old.data)["items"][0]["primary"]["name"], "old");
        assert_eq!(Arc::strong_count(&old_callback), 1);
        let next = bridge_next_page(&old.page, &token).await.unwrap().unwrap();
        assert!(decode(&next.data)["items"].as_array().unwrap().is_empty());
        assert_eq!(
            decode(&next.data)["provider_results"][0]["outcome"]["error"]["details"]["invalid_request"],
            "unknown_provider"
        );
    });
}

#[test]
fn cancels_pending_work_and_rejects_new_requests_after_close() {
    block_on(async {
        for closing in [false, true] {
            let client = bridge_client_create(None).unwrap();
            let token = bridge_cancellation_create();
            let (started_sender, started) = oneshot::channel();
            let (settled_sender, settled) = oneshot::channel();
            let signals = Mutex::new(Some((started_sender, settled_sender)));
            bridge_client_register_provider(
                &client,
                "fixture".into(),
                SEARCH_CAPABILITY.into(),
                None,
                move |_, token| {
                    let (started, settled) = signals.lock().unwrap().take().unwrap();
                    Box::pin(async move {
                        started.send(()).unwrap();
                        bridge_cancellation_wait(&token).await;
                        assert!(bridge_cancellation_is_cancelled(&token));
                        settled.send(()).unwrap();
                        success(json!({"foods":[]}))
                    })
                },
            )
            .await
            .unwrap();
            let (result, ()) = join!(
                bridge_search(&client, "pending".into(), None, &token),
                async {
                    started.await.unwrap();
                    if closing {
                        bridge_client_close(&client).await.unwrap();
                    } else {
                        bridge_cancellation_cancel(&token);
                        assert!(bridge_cancellation_is_cancelled(&token));
                    }
                    settled.await.unwrap();
                }
            );
            assert_eq!(result.err().unwrap().code, BridgeErrorCode::Cancelled);
            bridge_client_close(&client).await.unwrap();
            assert_eq!(
                bridge_client_lifecycle(&client).await.unwrap(),
                BridgeLifecycle::Closed
            );
            let token = bridge_cancellation_create();
            let problem = bridge_search(&client, "again".into(), None, &token)
                .await
                .err()
                .unwrap();
            assert_eq!(problem.code, BridgeErrorCode::ClientClosed);
        }
    });
}

#[test]
fn uses_shared_validation_and_calculation_for_typed_models() {
    let wire = bridge_food_json(food("fixture", "first").to_string()).unwrap();
    let data: Value = serde_json::from_str(&wire).unwrap();
    let nutrition = data["nutrition"].to_string();
    let scaled = bridge_calculate_nutrition(nutrition.clone(), 250.0, "g".into()).unwrap();
    let scaled: Value = serde_json::from_str(&scaled).unwrap();
    assert_eq!(scaled["amount"], 250.0);
    assert_eq!(scaled["nutrients"]["protein"]["kind"], "sdk_calculated");
    assert_eq!(scaled["nutrients"]["protein"]["value"], 0.0);
    let problem = bridge_calculate_nutrition(nutrition, 250.0, "mL".into()).unwrap_err();
    assert_eq!(problem.code, BridgeErrorCode::UnsupportedOperation);
    assert_eq!(
        bridge_convert_unit(0.5, "g".into(), "mg".into()).unwrap(),
        500.0
    );
    assert_eq!(
        bridge_food_json(r#"{"name": "unattributed"}"#.into())
            .unwrap_err()
            .code,
        BridgeErrorCode::Parse
    );
}

#[test]
fn provider_resilience_inherits_client_defaults_and_runs_local_diagnostics() {
    block_on(async {
        let client = bridge_client_create(Some(BridgeClientConfig {
            defaults_json: None,
            max_concurrent_providers: None,
            cache_enabled: Some(false),
            cache_max_entries: None,
            cache_ttl_millis: None,
            resilience: Some(BridgeResilienceConfig {
                timeout_millis: Some(4_000),
                max_retries: Some(1),
                initial_backoff_millis: Some(1),
                max_backoff_millis: Some(2),
                failure_threshold: None,
                cooldown_millis: None,
                rate_limit: Some(BridgeRateLimit {
                    max_attempts: 2,
                    window_millis: 60_000,
                }),
            }),
            log_level: Some(BridgeLogLevel::Debug),
        }))
        .unwrap();

        let attempts = Arc::new(Mutex::new(0u32));
        let counter = Arc::clone(&attempts);
        // Partial provider override changes only timeout_millis; must inherit max_retries (1) and rate_limit (1/60s).
        bridge_client_register_provider(
            &client,
            "inherited".into(),
            SEARCH_CAPABILITY.into(),
            Some(BridgeProviderConfig {
                enabled: None,
                priority: None,
                defaults_json: None,
                cache_ttl_millis: None,
                resilience: Some(BridgeResilienceConfig {
                    timeout_millis: Some(2_000),
                    max_retries: None,
                    initial_backoff_millis: None,
                    max_backoff_millis: None,
                    failure_threshold: None,
                    cooldown_millis: None,
                    rate_limit: None,
                }),
                max_cache_ttl_millis: None,
                quota: None,
            }),
            move |_, _| {
                let counter = Arc::clone(&counter);
                Box::pin(async move {
                    let mut count = counter.lock().unwrap();
                    *count += 1;
                    if *count == 1 {
                        BridgeProviderResponse {
                            payload_json: None,
                            error: Some(BridgeError {
                                code: BridgeErrorCode::Network,
                                http_status: None,
                                retry_after_millis: None,
                                invalid_request: None,
                            }),
                        }
                    } else {
                        success(json!({"foods": [food("inherited", "after-retry")]}))
                    }
                })
            },
        )
        .await
        .unwrap();

        let token = bridge_cancellation_create();
        let res = bridge_search(&client, "oats".into(), None, &token)
            .await
            .unwrap();
        let data = decode(&res.data);
        // Retried once using inherited max_retries=1, succeeding on the 2nd attempt.
        assert_eq!(*attempts.lock().unwrap(), 2);
        assert_eq!(data["items"][0]["primary"]["name"], "after-retry");

        // Next call hits inherited rate_limit (1 attempt consumed inside 60s window; wait: retries don't count as quota or do they? Either way 2nd call hits rate limit if 1/window).
        // Let's verify inherited rate_limit blocks a subsequent call inside the 60s window.
        let second = bridge_search(&client, "second".into(), None, &token)
            .await
            .unwrap();
        let second_data = decode(&second.data);
        assert_eq!(
            second_data["provider_results"][0]["outcome"]["error"]["code"],
            "rate_limit"
        );
    });
}

#[test]
fn ranker_management_cache_and_registration_guards() {
    block_on(async {
        let client = bridge_client_create_with_ranker(
            Some(BridgeClientConfig {
                defaults_json: None,
                max_concurrent_providers: None,
                cache_enabled: Some(true),
                cache_max_entries: Some(8),
                cache_ttl_millis: Some(30_000),
                resilience: None,
                log_level: Some(BridgeLogLevel::Info),
            }),
            |request, _token| {
                Box::pin(async move {
                    let candidates: Vec<Value> =
                        serde_json::from_str(&request.candidates_json).unwrap();
                    assert_eq!(candidates.len(), 2);
                    if request.query == "rank_err" {
                        return BridgeRankerResponse {
                            scores: None,
                            error: Some(BridgeError {
                                code: BridgeErrorCode::UnsupportedOperation,
                                http_status: None,
                                retry_after_millis: None,
                                invalid_request: None,
                            }),
                        };
                    }
                    if request.query == "rank_bad_score" {
                        return BridgeRankerResponse {
                            scores: Some(vec!["not_an_int".into(), "1".into()]),
                            error: None,
                        };
                    }
                    let scores = candidates
                        .iter()
                        .map(|c| {
                            if c["food"]["identity"]["external_id"] == "preferred" {
                                "100".into()
                            } else {
                                "-10".into()
                            }
                        })
                        .collect();
                    BridgeRankerResponse {
                        scores: Some(scores),
                        error: None,
                    }
                })
            },
        )
        .await
        .unwrap();

        let hits = Arc::new(Mutex::new(0usize));
        let hits_cb = Arc::clone(&hits);
        let cacheable_caps =
            r#"{"text_search":true,"pagination":true,"restrictions":{"allow_caching":true}}"#;
        bridge_client_register_provider(
            &client,
            "pantry".into(),
            cacheable_caps.into(),
            None,
            move |_, _| {
                let hits_cb = Arc::clone(&hits_cb);
                Box::pin(async move {
                    *hits_cb.lock().unwrap() += 1;
                    success(json!({
                        "foods": [food("pantry", "ordinary"), food("pantry", "preferred")]
                    }))
                })
            },
        )
        .await
        .unwrap();

        let err_web = bridge_client_register_web_provider(&client, "off".into(), "{}".into(), None)
            .await
            .unwrap_err();
        assert_eq!(err_web.code, BridgeErrorCode::UnsupportedOperation);

        let err_invalid_id = bridge_client_register_native_provider(
            &client,
            "".into(),
            "/nonexistent.so".into(),
            "{}".into(),
            None,
        )
        .await
        .unwrap_err();
        assert_eq!(err_invalid_id.code, BridgeErrorCode::InvalidRequest);

        let err_missing_lib = bridge_client_register_native_provider(
            &client,
            "missing".into(),
            "/nonexistent.so".into(),
            "{}".into(),
            None,
        )
        .await
        .unwrap_err();
        assert_eq!(err_missing_lib.code, BridgeErrorCode::ProviderUnavailable);

        bridge_client_disable_provider(&client, "pantry".into())
            .await
            .unwrap();
        assert!(
            !bridge_client_get_provider(&client, "pantry".into())
                .await
                .unwrap()
                .unwrap()
                .enabled
        );
        bridge_client_enable_provider(&client, "pantry".into())
            .await
            .unwrap();
        bridge_client_set_provider_priority(&client, "pantry".into(), 9)
            .await
            .unwrap();
        assert_eq!(bridge_client_providers(&client).await.unwrap().len(), 1);

        let token = bridge_cancellation_create();
        let rank_opts = Some(r#"{"ranking":"custom"}"#.into());
        let ok_res = bridge_search(&client, "rank_ok".into(), rank_opts.clone(), &token)
            .await
            .unwrap();
        assert_eq!(
            decode(&ok_res.data)["items"][0]["primary"]["identity"]["external_id"],
            "preferred"
        );
        // Cached second call does not re-invoke callback until cleared.
        let _ = bridge_search(&client, "rank_ok".into(), rank_opts.clone(), &token)
            .await
            .unwrap();
        assert_eq!(*hits.lock().unwrap(), 1);
        bridge_client_clear_cache(&client).await.unwrap();
        let _ = bridge_search(&client, "rank_ok".into(), rank_opts.clone(), &token)
            .await
            .unwrap();
        assert_eq!(*hits.lock().unwrap(), 2);

        let rank_err = bridge_search(&client, "rank_err".into(), rank_opts.clone(), &token)
            .await
            .err()
            .unwrap();
        assert_eq!(rank_err.code, BridgeErrorCode::UnsupportedOperation);

        let bad_score = bridge_search(&client, "rank_bad_score".into(), rank_opts, &token)
            .await
            .err()
            .unwrap();
        assert_eq!(bad_score.code, BridgeErrorCode::Parse);

        bridge_client_remove_provider(&client, "pantry".into())
            .await
            .unwrap();
        assert!(
            bridge_client_get_provider(&client, "pantry".into())
                .await
                .unwrap()
                .is_none()
        );
        bridge_client_close(&client).await.unwrap();
    });
}
