GOHOSTOS:=$(shell go env GOHOSTOS)
GOPATH:=$(shell go env GOPATH)
VERSION=$(shell git describe --tags --always)

ifeq ($(GOHOSTOS), windows)
	#the `find.exe` is different from `find` in bash/shell.
	#to see https://docs.microsoft.com/en-us/windows-server/administration/windows-commands/find.
	#changed to use git-bash.exe to run find cli or other cli friendly, caused of every developer has a Git.
	Git_Bash= $(subst cmd\,bin\bash.exe,$(dir $(shell where git)))
	INTERNAL_DOMAIN_PROTO_FILES=$(shell $(Git_Bash) -c "find internal/app/domain -name *.proto")
	API_PROTO_FILES=$(shell $(Git_Bash) -c "find api -name *.proto")
	API_PB_GO_FILES=$(shell $(Git_Bash) -c "find api -name *.pb.go")
else
	INTERNAL_DOMAIN_PROTO_FILES=$(shell find internal/app/domain -name '*.proto')
	CONF_PROTO_FILES=$(shell find internal/conf -name *.proto)
	API_PROTO_FILES=$(shell find api -name '*.proto')
	API_PB_GO_FILES=$(shell find api -name *.pb.go)
endif

###################################### 依赖工具 ######################################

.PHONY: init
# 初始化项目工具和环境
init:
# 安装proto-gen-http等工具
	go install codeup.aliyun.com/qimao/leo/code-auto/protoc-gen-gin-http-leo@latest
	go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.28.1
	go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@v1.2.0
	go install github.com/favadi/protoc-go-inject-tag@latest
	go install github.com/google/gnostic/cmd/protoc-gen-openapi@v0.6.9
	go install go.uber.org/mock/mockgen@latest
	go install github.com/envoyproxy/protoc-gen-validate@latest
	go install mvdan.cc/gofumpt@latest
	go install codeup.aliyun.com/qimao/go-contrib/protoc-gen-go-enum@latest
	go install github.com/pseudomuto/protoc-gen-doc/cmd/protoc-gen-doc@latest

###################################### 代码生成 ######################################
.PHONY: all
# 重新生产代码并编译
all:
	make api;
	make gen;
	make wire;

.PHONY: api
# 由 proto 生成接口层代码
api:
	protoc --proto_path=./api \
		   --proto_path=./third_party \
		   --go_out=paths=source_relative:./api \
		   --gin-http-leo_out=paths=source_relative:./api \
		   --go-grpc_out=. \
		   --go-grpc_opt=module=codeup.aliyun.com/qimao/platform/eas \
		   --openapi_out=fq_schema_naming=true,naming=proto,default_response=false:. \
		   --validate_out=paths=source_relative,lang=go:./api \
		   $(API_PROTO_FILES)
	@find . -name '*.pb.go' |grep -v vendor | xargs -n1 -IX bash -c 'sed s/,omitempty// X > X.tmp && mv X{.tmp,}'
	@@make fmt
	@devopsctl apisync -F 355472 -f openapi.yaml

.PHONY: repo
# 生成数据库repo层代码
repo:
	contribc sqlgen gorm \
	-d 'jcptydlm:jcptydlm8@(rm-uf6j518lfti4m0vfono.mysql.rds.aliyuncs.com:3306)/offline?charset=utf8mb4&parseTime=True&loc=Local' \
	-t 'offline_package' \
	--output 'internal/ol.biz/domain/repo' \
   --repo-output 'internal/ol.biz/domain/service' \
   --entity-output 'internal/ol.biz/domain/entity' \
	--repo-package 'codeup.aliyun.com/qimao/platform/app-plugin/internal/ol.biz/domain/service' \
	--entity-package 'codeup.aliyun.com/qimao/platform/app-plugin/internal/ol.biz/domain/entity'


.PHONY: gen
# 生成go代码
gen:
	go mod tidy
	GOFLAGS=-mod=mod go generate ./...

.PHONY: wire
# 生成wire代码
wire:
	cd cmd && wire ./...

.PHONY: inject-tag
# inject-tag 使用 protocol file 注释覆盖 struct 的tag
inject-tag:
	@ls $(API_PB_GO_FILES) | xargs -n1 -I {} protoc-go-inject-tag -input={}


.PHONY: build
# build 编译
build:
	mkdir -p bin/ && go build -ldflags "-X main.Version=$(VERSION)" -o ./bin/ ./cmd/...

.PHONY: openapi-json
# openapi-json 生成openapi-json
openapi-json:
	swagger-codegen generate -i ./openapi.yaml -l openapi

###################################### 测试模块 ######################################

.PHONY: ut
# 单元测试
ut:
	$(eval PKG_LIST := $(shell go list ./pkg/... | grep -v -E "(middleware|constants)"))
	$(eval DOMAIN_LIST := $(shell go list ./internal/domain/... | grep -v repo))
	@echo "运行单元测试..."
	go test -v -cover $(DOMAIN_LIST) $(PKG_LIST)
	@echo "生成覆盖率报告..."
	go test -coverprofile=coverage.out $(DOMAIN_LIST) $(PKG_LIST) && go tool cover -html=coverage.out -o coverage.html
	@echo "覆盖率报告已生成: coverage.html"

# 集成测试
test:
	go run tests/*.go
