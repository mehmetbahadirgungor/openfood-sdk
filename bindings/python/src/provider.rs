use openfood::{
    BatchItem, ErrorCode, Food, FoodProvider, Gtin, ProviderCapabilities, SdkError, async_trait,
    provider::{
        ProviderBarcodeResult, ProviderCursor, ProviderOptions, ProviderSearchPage,
        ProviderSearchRequest,
    },
};
use openfood_provider_wire::operation::{
    CallOptions, ProviderCall, ProviderCallPacket, ProviderReply, ProviderReplyPacket,
};
use pyo3::prelude::*;
use pyo3_async_runtimes::{into_future_with_locals, tokio::get_current_locals};

use crate::NativeCancellation;

pub(crate) struct PythonProvider {
    pub(crate) id: String,
    pub(crate) capabilities: ProviderCapabilities,
    pub(crate) callback: Py<PyAny>,
}

impl PythonProvider {
    async fn call(
        &self,
        request: ProviderCall,
        options: &ProviderOptions,
    ) -> Result<ProviderReply, SdkError> {
        let packet = ProviderCallPacket::new(request, CallOptions::from(options));
        let packet = serde_json::to_string(&packet).map_err(|_| parse_error())?;
        let token = options.cancellation.child_token();
        let _cancel_on_drop = token.clone().drop_guard();
        let reply = Python::attach(|py| {
            let locals = get_current_locals(py)?;
            let signal = Py::new(py, NativeCancellation(token))?;
            let coroutine = self.callback.bind(py).call1((packet, signal))?;
            into_future_with_locals(&locals, coroutine)
        })
        .map_err(|_| parse_error())?
        .await
        .map_err(|_| parse_error())?;
        let text: String = Python::attach(|py| reply.extract(py)).map_err(|_| parse_error())?;
        let reply: ProviderReplyPacket = serde_json::from_str(&text).map_err(|_| parse_error())?;
        reply.into_result()
    }
}

#[async_trait]
impl FoodProvider for PythonProvider {
    fn id(&self) -> &str {
        &self.id
    }

    fn capabilities(&self) -> ProviderCapabilities {
        self.capabilities
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        let reply = self
            .call(
                ProviderCall::Search {
                    query: request.query.clone(),
                    page_size: request.page_size,
                    cursor: request
                        .cursor
                        .as_ref()
                        .map(|cursor| cursor.as_str().to_owned()),
                    filters: request.filters.clone(),
                },
                options,
            )
            .await?;
        let ProviderReply::Search {
            foods,
            total_count,
            next_cursor,
            partial_error,
        } = reply
        else {
            return Err(parse_error());
        };
        Ok(ProviderSearchPage {
            foods,
            total_count,
            next_cursor: next_cursor.map(ProviderCursor::new),
            partial_error,
        })
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        let reply = self
            .call(ProviderCall::Barcode { gtin: gtin.clone() }, options)
            .await?;
        let ProviderReply::Barcode {
            foods,
            partial_error,
        } = reply
        else {
            return Err(parse_error());
        };
        Ok(ProviderBarcodeResult {
            foods,
            partial_error,
        })
    }

    async fn get_by_id(
        &self,
        external_id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let reply = self
            .call(
                ProviderCall::Id {
                    external_id: external_id.to_owned(),
                },
                options,
            )
            .await?;
        let ProviderReply::Id { food } = reply else {
            return Err(parse_error());
        };
        Ok(food.map(|food| *food))
    }

    async fn get_batch(
        &self,
        external_ids: &[String],
        options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        let reply = self
            .call(
                ProviderCall::Batch {
                    external_ids: external_ids.to_vec(),
                },
                options,
            )
            .await?;
        let ProviderReply::Batch { items } = reply else {
            return Err(parse_error());
        };
        Ok(items)
    }
}

fn parse_error() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
